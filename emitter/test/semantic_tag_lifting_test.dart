import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

String _emit(
  Map<String, Object?> root, {
  bool splitStyles = false,
  bool states = true,
  bool webLinks = true,
}) {
  final page = Page.fromJson({
    'width': 390,
    'height': 844,
    'root': root,
  }, id: 'semantic_case');
  final e = Emitter(
    page,
    Tokens(),
    options: Options(splitStyles: splitStyles, states: states, webLinks: webLinks),
  );
  e.lower();
  return e.render();
}

void main() {
  group('genuine semantic HTML tag lifting', () {
    test('<img alt="..."> emits semanticLabel and <img alt=""> emits excludeFromSemantics', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px'},
        'children': [
          {
            'id': 'img1',
            'tag': 'img',
            'attrs': {'src': 'picture:hero', 'alt': 'Mountain sunrise'},
            'natural': {'width': 320, 'height': 180},
            'style': {'display': 'block', 'width': '320px', 'height': '180px'},
            'children': [],
          },
          {
            'id': 'img2',
            'tag': 'img',
            'attrs': {'src': 'picture:decor', 'alt': ''},
            'natural': {'width': 32, 'height': 32},
            'style': {'display': 'block', 'width': '32px', 'height': '32px'},
            'children': [],
          },
        ],
      });
      expect(code, contains("semanticLabel: 'Mountain sunrise'"));
      expect(code, contains('excludeFromSemantics: true'));
    });

    test('<input type="checkbox"> and <input type="radio"> lift to HtmlCheckbox and HtmlRadio', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'gap': '8px', 'width': '200px'},
        'children': [
          {
            'id': 'cb1',
            'tag': 'input',
            'attrs': {'type': 'checkbox', 'checked': '', 'aria-label': 'Newsletter'},
            'control': {'kind': 'checkbox', 'checked': true, 'disabled': false},
            'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
            'children': [],
          },
          {
            'id': 'rd1',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'g', 'aria-label': 'Option A'},
            'control': {'kind': 'radio', 'checked': false, 'disabled': false},
            'style': {
              'display': 'inline-block',
              'width': '16px',
              'height': '16px',
              'accent-color': 'rgb(217, 66, 11)',
            },
            'children': [],
          },
        ],
      }, webLinks: false);
      expect(code, contains('HtmlCheckbox('));
      expect(code, contains("label: 'Newsletter'"));
      expect(code, contains('HtmlRadio('));
      expect(code, contains("label: 'Option A'"));
      expect(code, contains("import 'form_controls.dart';"));
      expect(code, isNot(contains("Text('✓'")));
    });

    test('determinate <progress> and <meter> lift to Semantics + fill bars with track part color and finite fallback', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px'},
        'children': [
          {
            'id': 'p1',
            'tag': 'progress',
            'attrs': {'value': '6.4', 'max': '20', 'aria-label': 'Upload progress'},
            'parts': {
              'progress-bar': {
                'style': {'background-color': 'rgb(230, 232, 235)'},
              },
            },
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '8px',
              'appearance': 'none',
              'background-color': 'rgb(235, 230, 218)',
              'color': 'rgb(49, 100, 78)',
            },
            'children': [],
          },
          {
            'id': 'm1',
            'tag': 'meter',
            'attrs': {'value': '1350', 'min': '0', 'max': '2325'},
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '8px',
              'appearance': 'none',
              'background-color': 'rgb(235, 230, 218)',
            },
            'children': [],
          },
          {
            'id': 'p_indet',
            'tag': 'progress',
            'attrs': {},
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '8px',
              'appearance': 'none',
              'background-color': 'rgb(235, 230, 218)',
            },
            'children': [],
          },
        ],
      });
      expect(code, contains("label: 'Upload progress'"));
      expect(code, contains("value: '32%'"));
      expect(code, contains('widthFactor: 0.32'));
      expect(code, contains('Color(0xFFE6E8EB)'));
      expect(code, contains("value: '58%'"));
      expect(code, contains('widthFactor: 0.5806'));
      expect(code, isNot(contains('package:flutter/material.dart')));
    });

    test('genuine <button> and <a> exclude decorative child text when aria-label is set; styled <div> is never lifted', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px'},
        'children': [
          {
            'id': 'b1',
            'tag': 'button',
            'attrs': {'aria-label': 'Close dialog'},
            'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'X'},
            ],
          },
          {
            'id': 'a1',
            'tag': 'a',
            'attrs': {'href': '/home', 'aria-label': 'Go home'},
            'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'H'},
            ],
          },
          {
            'id': 'd1',
            'tag': 'div',
            'attrs': {'aria-label': 'Card box'},
            'style': {
              'display': 'block',
              'width': '120px',
              'height': '40px',
              'background-color': 'rgb(37, 99, 235)',
              'border-top-left-radius': '8px',
            },
            'children': [
              {'text': 'Not a button'},
            ],
          },
        ],
      }, webLinks: false);
      expect(code, contains("Semantics(button: true, label: 'Close dialog'"));
      expect(code, contains("Semantics(link: true, label: 'Go home'"));
      expect(code, contains('ExcludeSemantics('));
      expect(code, isNot(contains("label: 'Card box'")));
    });

    test('literal strings quoting form widget names do not trigger unused form_controls import', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px'},
        'children': [
          {
            'id': 'p1',
            'tag': 'p',
            'style': {'display': 'block', 'font-size': '14px', 'line-height': '20px'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'Example: HtmlCheckbox(checked: false) and HtmlDatePickerIcon()'},
            ],
          },
          {
            'id': 'b1',
            'tag': 'button',
            'attrs': {'aria-label': 'HtmlDatePickerIcon(size: 14)'},
            'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
            'children': [],
          },
        ],
      }, webLinks: false);
      expect(code, isNot(contains("import 'form_controls.dart';")));
    });

    test(
      'generated standalone and web packages pass strict flutter analyze and live Flutter widget + semantics tests',
      () {
        Page buildAdversarialPage() => Page.fromJson({
          'width': 390,
          'height': 844,
          'stateIndex': {
            'cb_cond:checked': ['cb_cond'],
            'cb_cond:hover': ['cb_cond'],
            'scheme:dark': ['cb_cond'],
            'rng_focus:focus': ['rng_focus'],
          },
          'root': {
            'id': 'root',
            'tag': 'div',
            'style': {'display': 'block', 'width': '390px', 'position': 'relative'},
            'children': [
              // 1. P0 #1: Conditional accent-color on checkbox (:checked + :hover + scheme:dark) and radio.
              {
                'id': 'cb_cond',
                'tag': 'input',
                'attrs': {'type': 'checkbox', 'aria-label': 'Enable alerts'},
                'control': {'kind': 'checkbox', 'checked': false, 'disabled': false},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'states': {
                  'cb_cond:checked': {
                    'style': {'accent-color': 'rgb(0, 128, 0)'},
                  },
                  'cb_cond:hover': {
                    'style': {'accent-color': 'rgb(20, 100, 220)'},
                  },
                  'scheme:dark': {
                    'style': {'accent-color': 'rgb(96, 165, 250)'},
                  },
                },
                'children': [],
              },
              {
                'id': 'rd_cond',
                'tag': 'input',
                'attrs': {'type': 'radio', 'name': 'tier', 'aria-label': 'Pro tier'},
                'control': {'kind': 'radio', 'checked': true, 'disabled': false},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'ranges': [
                  {
                    'min': 768,
                    'max': null,
                    'style': {'accent-color': 'rgb(124, 58, 237)'},
                  },
                ],
                'children': [],
              },
              // Focus-only range background-color (must emit non-nullable trackColor).
              {
                'id': 'rng_focus',
                'tag': 'input',
                'attrs': {'type': 'range', 'min': '0', 'max': '100', 'value': '50'},
                'control': {'kind': 'range', 'value': '50', 'disabled': false},
                'style': {
                  'display': 'inline-block',
                  'appearance': 'auto',
                  'background-color': 'rgb(255, 255, 255)',
                  'width': '120px',
                  'height': '16px',
                },
                'states': {
                  'rng_focus:focus': {
                    'style': {'background-color': 'rgb(220, 230, 240)'},
                  },
                },
                'children': [],
              },
              // 2. P1 #12: Disabled checked checkbox + associated label (must stay checked & disabled).
              {
                'id': 'cb_dis',
                'tag': 'input',
                'attrs': {'id': 'dis_id', 'type': 'checkbox', 'checked': '', 'disabled': '', 'aria-label': 'Locked'},
                'control': {'kind': 'checkbox', 'checked': true, 'disabled': true},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'children': [],
              },
              {
                'id': 'lbl_dis',
                'tag': 'label',
                'attrs': {'for': 'dis_id'},
                'style': {'display': 'inline-block', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'Locked label'},
                ],
              },
              // 3. P1 #12: Accessible button & link with aria-label + visual child text.
              {
                'id': 'btn_close',
                'tag': 'button',
                'attrs': {'aria-label': 'Close'},
                'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'X'},
                ],
              },
              {
                'id': 'lnk_home',
                'tag': 'a',
                'attrs': {'href': '/home', 'aria-label': 'Home'},
                'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'H'},
                ],
              },
              // 4. P0 #5: Determinate <progress value="0.5" height: auto> and value="0" in inline flow.
              {
                'id': 'prog_auto',
                'tag': 'progress',
                'attrs': {'value': '0.5', 'aria-label': 'Upload progress'},
                'parts': {
                  'progress-bar': {
                    'style': {'background-color': 'rgb(229, 231, 235)'},
                  },
                },
                'style': {'display': 'inline-block', 'width': '100px', 'height': 'auto'},
                'children': [],
              },
              {
                'id': 'prog_zero',
                'tag': 'progress',
                'attrs': {'value': '0', 'aria-label': 'Empty progress'},
                'style': {'display': 'inline-block', 'width': '100px', 'height': 'auto'},
                'children': [],
              },
              // 5. P0 #4: Unbounded abspos auto-width date input + narrow 20px disabled date input.
              {
                'id': 'date_abs',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2026-12-13'},
                'control': {'kind': 'date', 'value': '2026-12-13', 'disabled': false},
                'style': {
                  'display': 'block',
                  'position': 'absolute',
                  'left': '0px',
                  'top': '220px',
                  'font-size': '14px',
                  'line-height': '20px',
                },
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              },
              {
                'id': 'date_narrow',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2026-12-13', 'disabled': ''},
                'control': {'kind': 'date', 'value': '2026-12-13', 'disabled': true},
                'style': {
                  'display': 'inline-block',
                  'width': '20px',
                  'padding-left': '3px',
                  'padding-right': '3px',
                  'border-left-width': '1px',
                  'border-right-width': '1px',
                  'border-left-style': 'solid',
                  'border-right-style': 'solid',
                  'font-size': '14px',
                  'line-height': '20px',
                },
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              },
              // 6. P0 #3: Gapped percentage row inside stretching flex row (IntrinsicHeight).
              {
                'id': 'stretch_row',
                'tag': 'div',
                'style': {'display': 'flex', 'align-items': 'stretch', 'width': '360px'},
                'children': [
                  {
                    'id': 's_lbl',
                    'tag': 'div',
                    'style': {'display': 'block', 'flex-shrink': '0'},
                    'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                    'children': [
                      {'text': 'Row'},
                    ],
                  },
                  {
                    'id': 's_pct',
                    'tag': 'div',
                    'style': {
                      'display': 'flex',
                      'flex-grow': '1',
                      'flex-basis': '0%',
                      'min-width': '0px',
                      'column-gap': '8px',
                    },
                    'children': [
                      {
                        'id': 's_a',
                        'tag': 'div',
                        'style': {
                          'display': 'block',
                          'width': '45%',
                          'height': '50px',
                          'background-color': 'rgb(10, 10, 10)',
                        },
                      },
                      {
                        'id': 's_b',
                        'tag': 'div',
                        'style': {
                          'display': 'block',
                          'width': '45%',
                          'height': '20px',
                          'background-color': 'rgb(20, 20, 20)',
                        },
                      },
                    ],
                  },
                ],
              },
            ],
          },
        }, id: 'adversarial_controls');

        Page buildLiteralOnlyPage() => Page.fromJson({
          'width': 390,
          'height': 844,
          'root': {
            'id': 'root',
            'tag': 'div',
            'style': {'display': 'block', 'width': '320px'},
            'children': [
              {
                'id': 't1',
                'tag': 'p',
                'style': {'display': 'block', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'Literal HtmlCheckbox(checked: false) and HtmlDatePickerIcon()'},
                ],
              },
            ],
          },
        }, id: 'literal_only');

        for (final webLinks in [false, true]) {
          final tmp = Directory.systemTemp.createTempSync('h2f_sem_live_${webLinks ? 'web' : 'app'}_');
          addTearDown(() => tmp.deleteSync(recursive: true));
          final pkgDir = Directory('${tmp.path}/pkg');
          writePackage(
            [buildAdversarialPage(), buildLiteralOnlyPage()],
            pkgDir.path,
            name: 'sem_pkg',
            options: Options(splitStyles: true, states: true, webLinks: webLinks),
          );

          final runtimeImport = webLinks ? 'html_request.dart' : 'form_controls.dart';
          File('${pkgDir.path}/test/live_semantics_test.dart').writeAsStringSync('''
import 'dart:ui' show SemanticsAction;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sem_pkg/sem_pkg.dart';
import 'package:sem_pkg/src/$runtimeImport' show HtmlCheckbox;

void main() {
  testWidgets('adversarial semantic controls mount without exception and expose exact a11y + disabled behavior', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        debugShowCheckedModeBanner: false,
        builder: (_, _) => const AdversarialControls(),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 1. Close button announces 'Close' (not 'Close\\nX') with button flag & tap action.
    final closeFinder = find.bySemanticsLabel('Close');
    expect(closeFinder, findsOneWidget);
    final closeSem = tester.getSemantics(closeFinder);
    expect(closeSem.label, equals('Close'));
    expect(closeSem.flagsCollection.isButton, isTrue);
    expect(closeSem.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    // 2. Home link announces 'Home' (not 'Home\\nH') with link flag & tap action.
    final homeFinder = find.bySemanticsLabel('Home');
    expect(homeFinder, findsOneWidget);
    final homeSem = tester.getSemantics(homeFinder);
    expect(homeSem.label, equals('Home'));
    expect(homeSem.flagsCollection.isLink, isTrue);
    expect(homeSem.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    // 3. Determinate progress bar with height: auto has finite size & accessible name/value.
    final progFinder = find.bySemanticsLabel('Upload progress');
    expect(progFinder, findsOneWidget);
    final progSem = tester.getSemantics(progFinder);
    expect(progSem.value, equals('50%'));
    final progSize = tester.getSize(progFinder);
    expect(progSize.width, closeTo(100, 0.5));
    expect(progSize.height, closeTo(16, 0.5));

    // 4. Disabled checked checkbox stays checked when tapping either checkbox or associated label.
    final disFinder = find.byWidgetPredicate((w) => w is HtmlCheckbox && w.label == 'Locked');
    expect(disFinder, findsOneWidget);
    expect(tester.widget<HtmlCheckbox>(disFinder).checked, isTrue);
    expect(tester.widget<HtmlCheckbox>(disFinder).enabled, isFalse);
    await tester.tap(disFinder);
    await tester.pump();
    expect(tester.widget<HtmlCheckbox>(disFinder).checked, isTrue);
    await tester.tap(find.text('Locked label'));
    await tester.pump();
    expect(tester.widget<HtmlCheckbox>(disFinder).checked, isTrue);

    // 5. Enabled checkbox toggles on tap AND updates conditional :checked accentColor to green.
    final enFinder = find.byWidgetPredicate((w) => w is HtmlCheckbox && w.label == 'Enable alerts');
    expect(enFinder, findsOneWidget);
    expect(tester.widget<HtmlCheckbox>(enFinder).checked, isFalse);
    expect(tester.widget<HtmlCheckbox>(enFinder).accentColor, equals(const Color(0xFF0075FF)));
    await tester.tap(enFinder);
    await tester.pump();
    expect(tester.widget<HtmlCheckbox>(enFinder).checked, isTrue);
    expect(tester.widget<HtmlCheckbox>(enFinder).accentColor, equals(const Color(0xFF008000)));
    expect(tester.takeException(), isNull);
    } finally {
      handle.dispose();
    }
  });
}
''');

          final pubGet = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');
          final analyze = Process.runSync(
            _flutter,
            ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: pkgDir.path,
          );
          expect(analyze.exitCode, 0, reason: 'flutter analyze (webLinks=$webLinks) failed:\n${analyze.stdout}\n${analyze.stderr}');
          final testRun = Process.runSync(
            _flutter,
            ['test', 'test/live_semantics_test.dart'],
            workingDirectory: pkgDir.path,
          );
          expect(testRun.exitCode, 0, reason: 'flutter test (webLinks=$webLinks) failed:\n${testRun.stdout}\n${testRun.stderr}');
        }
      },
      timeout: const Timeout(Duration(seconds: 180)),
    );
  });
}
