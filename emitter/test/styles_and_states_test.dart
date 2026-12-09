import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

Map<String, dynamic> _cardStatePage() => {
  'width': 1440,
  'height': 900,
  'tokens': {'--surface': '#ffffff', '--surface-dark': '#14161c', '--accent': '#ff6b35'},
  'stateIndex': {
    'scheme:dark': ['e1', 'e2', 'e3'],
    'e1:hover': ['e1', 'e2'],
    'e1:active': ['e1', 'e2'],
    'e1:hover:active': ['e1', 'e2'],
    'e3:hover': ['e3'],
    'scheme:dark e1:hover': ['e1', 'e2', 'e3'],
    'scheme:dark e1:hover e3:hover': ['e1', 'e2', 'e3'],
    'scheme:dark e1:hover:active e3:hover': ['e1', 'e2', 'e3'],
  },
  'root': {
    'id': 'e0',
    'tag': 'body',
    'style': {'display': 'block', 'background-color': 'rgb(243, 244, 247)'},
    'children': [
      {
        'id': 'e1',
        'tag': 'article',
        'attrs': {'class': 'card'},
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-left-radius': '16px',
          'border-top-right-radius': '16px',
          'border-bottom-right-radius': '16px',
          'border-bottom-left-radius': '16px',
          'transition-property': 'transform, background-color',
          'transition-duration': '0.2s',
          'transition-timing-function': 'ease',
        },
        'states': {
          'scheme:dark': {
            'style': {'background-color': 'rgb(20, 22, 28)'},
          },
          'e1:hover': {
            'style': {'transform': 'translateY(-4px)', 'background-color': 'rgb(248, 250, 252)'},
          },
          'e1:active': {
            'style': {'transform': 'translateY(-1px) scale(0.99)'},
          },
          'e1:hover:active': {
            'style': {'transform': 'translateY(-4px)'},
          },
          'scheme:dark e1:hover': {
            'style': {'transform': 'translateY(-4px)', 'background-color': 'rgb(30, 34, 44)'},
          },
          'scheme:dark e1:hover e3:hover': {
            'style': {'transform': 'translateY(-4px)', 'background-color': 'rgb(30, 34, 44)'},
          },
          'scheme:dark e1:hover:active e3:hover': {
            'style': {'transform': 'translateY(-4px)', 'background-color': 'rgb(30, 34, 44)'},
          },
        },
        'children': [
          {
            'id': 'e2',
            'tag': 'div',
            'attrs': {'class': 'card-media'},
            'style': {'display': 'block', 'background-color': 'rgb(231, 233, 238)', 'height': '120px'},
            'states': {
              'scheme:dark': {
                'style': {'background-color': 'rgb(38, 42, 52)'},
              },
              'scheme:dark e1:hover': {
                'style': {'background-color': 'rgb(38, 42, 52)'},
              },
              'scheme:dark e1:hover e3:hover': {
                'style': {'background-color': 'rgb(38, 42, 52)'},
              },
              'scheme:dark e1:hover:active e3:hover': {
                'style': {'background-color': 'rgb(38, 42, 52)'},
              },
            },
            'children': [],
          },
          {
            'id': 'e3',
            'tag': 'button',
            'attrs': {'class': 'cta'},
            'style': {'display': 'block', 'padding-top': '8px', 'padding-bottom': '8px'},
            'text': {'font-family': 'Helvetica', 'font-size': '14px', 'font-weight': '600', 'color': 'rgb(17, 20, 28)'},
            'states': {
              'scheme:dark': {
                'text': {'color': 'rgb(243, 244, 247)'},
              },
              'e3:hover': {
                'style': {'background-color': 'rgb(255, 107, 53)'},
                'text': {'color': 'rgb(255, 255, 255)'},
              },
              'scheme:dark e1:hover e3:hover': {
                'style': {'background-color': 'rgb(255, 107, 53)'},
                'text': {'color': 'rgb(255, 255, 255)'},
              },
            },
            'children': [
              {'text': 'Start workout'},
            ],
          },
        ],
      },
    ],
  },
};

void main() {
  test('state merge avoids SnappedBackground/DecoratedBox/Transform.scale forks and prunes redundant keys', () {
    final page = Page.fromJson(_cardStatePage(), id: 'card-demo');
    final tokens = Tokens();
    final em = Emitter(page, tokens, options: const Options(referenceOnly: true, sourceShapeOnly: true, states: true))
      ..lower();
    em.render();
    tokens.frozen = true;
    final code = em.render();

    // Descendant card-media and card itself merge SnappedBackground + DecoratedBox
    // via `snap:` instead of duplicating the subtree across hover/dark combinations.
    expect('SnappedBackground('.allMatches(code).length, lessThanOrEqualTo(4));
    expect('DecoratedBox('.allMatches(code).length, 0);
    // Transform.scale is neutral-wrapped cleanly so active state merges in place.
    expect('Transform.scale('.allMatches(code).length, 1);
    // Redundant compound keys where the subset key already produces the same value are pruned.
    expect(code, isNot(contains('e1:hover:active e3:hover')));
    expect(code, isNot(contains('e1:hover e3:hover')));
    // Dark mode and interactive states are preserved.
    expect(code, contains('context.isDark'));
    expect(code, contains('WidgetState.hovered'));
  });

  test('writePackage separates styles into <screen>_styles.dart and passes flutter analyze', () {
    final dir = Directory.systemTemp.createTempSync('h2f_split_styles_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final page = Page.fromJson(_cardStatePage(), id: 'card-demo');
    final cssBox = '${Directory.current.parent.path}/third_party/css_box';
    writePackage(
      [page],
      dir.path,
      name: 'split_styles_test',
      cssBox: cssBox,
      cssBoxPath: cssBox,
      options: const Options(referenceOnly: true, sourceShapeOnly: true, states: true, splitStyles: true),
    );

    final screenFile = File('${dir.path}/lib/src/card_demo.dart');
    final stylesFile = File('${dir.path}/lib/src/card_demo_styles.dart');
    expect(screenFile.existsSync(), isTrue);
    expect(stylesFile.existsSync(), isTrue);

    final screen = screenFile.readAsStringSync();
    final styles = stylesFile.readAsStringSync();
    expect(screen, contains("import 'card_demo_styles.dart' as styles;"));
    expect(screen, contains('styles.'));
    expect(screen, isNot(contains('BoxDecoration(')));
    expect(RegExp(r'\bTextStyle\(').hasMatch(screen), isFalse);
    expect(styles, contains('BoxDecoration'));
    expect(styles, contains('TextStyle'));
    expect(styles, contains('context.isDark'));
    expect(styles, contains('WidgetState.hovered'));

    // Exit-4 lint: zero hex names, zero neutral numbered tokens, zero numbered widgets.
    for (final code in [screen, styles]) {
      expect(RegExp(r'\bconst\s+c[0-9a-f]{6,8}\s*=').hasMatch(code), isFalse);
      expect(RegExp(r'\bconst\s+(?:insets|textStyle|decoration|bp)\d+\s*=').hasMatch(code), isFalse);
      expect(RegExp(r'\bclass\s+_[A-Za-z]+\d+\b').hasMatch(code), isFalse);
    }

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: dir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
  });

  test('extracts repeated stateful components, emits cursor, and hoists owner-parameterized styles', () {
    Map<String, dynamic> card(int n, String title) => {
      'id': 'c$n',
      'tag': 'article',
      'attrs': {'class': 'card'},
      'style': {
        'display': 'flex',
        'flex-direction': 'column',
        'cursor': 'pointer',
        'background-color': 'rgb(255, 255, 255)',
        'border-top-left-radius': '12px',
        'border-top-right-radius': '12px',
        'border-bottom-right-radius': '12px',
        'border-bottom-left-radius': '12px',
      },
      'states': {
        'c$n:hover': {
          'style': {'background-color': 'rgb(245, 247, 250)'},
        },
      },
      'children': [
        {
          'id': 't$n',
          'tag': 'h3',
          'attrs': {'class': 'title'},
          'style': {'display': 'block'},
          'text': {'font-size': '16px', 'color': 'rgb(17, 24, 39)'},
          'states': {
            'c$n:hover': {
              'text': {'color': 'rgb(234, 88, 12)'},
            },
          },
          'children': [
            {'text': title},
          ],
        },
      ],
    };

    final page = Page.fromJson({
      'width': 1200,
      'height': 800,
      'stateIndex': {
        'c1:hover': ['c1', 't1'],
        'c2:hover': ['c2', 't2'],
        'c3:hover': ['c3', 't3'],
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'list',
            'tag': 'section',
            'attrs': {'class': 'cards'},
            'style': {'display': 'flex', 'flex-direction': 'column'},
            'children': [card(1, 'Alpha'), card(2, 'Beta'), card(3, 'Gamma')],
          },
        ],
      },
    }, id: 'stateful-list');

    final dir = Directory.systemTemp.createTempSync('h2f_stateful_loop_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cssBox = '${Directory.current.parent.path}/third_party/css_box';
    writePackage(
      [page],
      dir.path,
      name: 'stateful_loop_test',
      cssBox: cssBox,
      cssBoxPath: cssBox,
      options: const Options(referenceOnly: true, sourceShapeOnly: true, states: true, splitStyles: true),
    );

    final screen = File('${dir.path}/lib/src/stateful_list.dart').readAsStringSync();
    final styles = File('${dir.path}/lib/src/stateful_list_styles.dart').readAsStringSync();
    expect(screen, contains('class _Card extends StatelessWidget'));
    expect(RegExp(r'child: _Card\(').allMatches(screen).length, 3);
    expect(screen, isNot(contains('for (final ')));
    expect(screen, contains('SystemMouseCursors.click'));
    expect(screen, isNot(contains('BoxDecoration(')));
    expect(RegExp(r'\bTextStyle\(').hasMatch(screen), isFalse);
    expect(styles, isNot(contains('String owner')));
    expect(styles, contains('WidgetState.hovered'));
    expect(screen, isNot(contains('cardId')));
    expect(screen, isNot(contains('titleId')));

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: dir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
  });

  test('hoisted background-image pictures() imports tokens.dart in _styles.dart and avoids unused import in screen', () {
    final page = Page.fromJson({
      'width': 390,
      'height': 844,
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'hero',
            'tag': 'div',
            'attrs': {'class': 'hero'},
            'style': {
              'display': 'block',
              'width': '390px',
              'height': '200px',
              'background-image': 'url("picture:hero-bg")',
              'background-size': 'cover',
              'background-position-x': '50%',
              'background-position-y': '50%',
              'background-repeat': 'no-repeat',
            },
          },
        ],
      },
    }, id: 'bg-pic-demo');

    final dir = Directory.systemTemp.createTempSync('h2f_bg_pic_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cssBox = '${Directory.current.parent.path}/third_party/css_box';
    writePackage(
      [page],
      dir.path,
      name: 'bg_pic_test',
      cssBox: cssBox,
      cssBoxPath: cssBox,
      options: const Options(referenceOnly: true, sourceShapeOnly: true, states: true, splitStyles: true),
    );

    final screen = File('${dir.path}/lib/src/bg_pic_demo.dart').readAsStringSync();
    final styles = File('${dir.path}/lib/src/bg_pic_demo_styles.dart').readAsStringSync();
    expect(styles, contains("import 'tokens.dart';"));
    expect(styles, contains("pictures('hero-bg')"));
    expect(screen, isNot(contains("import 'tokens.dart';")));

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: dir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
  });

  test('splitStyles preserves parameterized Sel branches and Sel.renames across united state widgets', () {
    Map<String, dynamic> tab(int n, String label, {required bool selected}) => {
      'id': 'tab$n',
      'tag': 'button',
      'attrs': {'class': 'tab', 'role': 'tab', 'aria-selected': '$selected'},
      'style': {
        'display': 'flex',
        'cursor': 'pointer',
        'background-color': selected ? 'rgb(255, 255, 255)' : 'rgb(241, 245, 249)',
      },
      'text': {
        'font-size': '14px',
        'color': selected ? 'rgb(15, 23, 42)' : 'rgb(100, 116, 139)',
      },
      'states': {
        'tab$n:active': {
          'style': {'transform': 'scale(0.96)'},
        },
        if (!selected)
          'tab$n:hover': {
            'text': {'color': 'rgb(15, 23, 42)'},
          },
      },
      'children': [
        {
          'id': 'lbl$n',
          'tag': 'span',
          'attrs': {'class': 'label'},
          'style': {'display': 'block'},
          'text': {
            'font-size': '14px',
            'color': selected ? 'rgb(15, 23, 42)' : 'rgb(100, 116, 139)',
          },
          'states': {
            if (!selected)
              'tab$n:hover': {
                'text': {'color': 'rgb(15, 23, 42)'},
              },
          },
          'children': [
            {'text': label},
          ],
        },
        {
          'id': 'cnt$n',
          'tag': 'span',
          'attrs': {'class': 'count'},
          'style': {
            'display': 'block',
            'padding-left': '6px',
            'padding-right': '6px',
            'background-color': selected ? 'rgb(251, 230, 216)' : 'rgb(233, 223, 211)',
            'border-top-left-radius': '999px',
            'border-top-right-radius': '999px',
            'border-bottom-right-radius': '999px',
            'border-bottom-left-radius': '999px',
          },
          'text': {'font-size': '12px', 'color': 'rgb(15, 23, 42)'},
          'children': [
            {'text': '${n * 3}'},
          ],
        },
      ],
    };

    final page = Page.fromJson({
      'width': 800,
      'height': 600,
      'stateIndex': {
        'tab1:active': ['tab1'],
        'tab2:active': ['tab2'],
        'tab3:active': ['tab3'],
        'tab2:hover': ['tab2', 'lbl2'],
        'tab3:hover': ['tab3', 'lbl3'],
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'tabs',
            'tag': 'div',
            'attrs': {'class': 'tabs', 'role': 'tablist'},
            'style': {'display': 'flex'},
            'children': [
              tab(1, 'Overview', selected: true),
              tab(2, 'Details', selected: false),
              tab(3, 'Reviews', selected: false),
            ],
          },
        ],
      },
    }, id: 'sel-tabs-demo');

    final dir = Directory.systemTemp.createTempSync('h2f_sel_tabs_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cssBox = '${Directory.current.parent.path}/third_party/css_box';
    writePackage(
      [page],
      dir.path,
      name: 'sel_tabs_test',
      cssBox: cssBox,
      cssBoxPath: cssBox,
      options: const Options(referenceOnly: true, sourceShapeOnly: true, states: true, splitStyles: true),
    );

    final screen = File('${dir.path}/lib/src/sel_tabs_demo.dart').readAsStringSync();
    final styles = File('${dir.path}/lib/src/sel_tabs_demo_styles.dart').readAsStringSync();
    expect(screen, contains('class _Tab extends StatelessWidget'));
    expect(screen, contains('final bool selected;'));
    expect(screen, contains('hover: !selected'));
    expect(RegExp(r'\(selected\s+\?').hasMatch(screen), isTrue);
    expect(styles, contains('WidgetState.hovered'));
    expect(screen, isNot(contains('required this.tabId')));
    expect(screen, isNot(contains('required this.countId')));

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: dir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
  });

  test('Wave 10: bandFork hoists shared subtrees into locals, merges OutlineRing/ConstrainedBox, compacts clamp, lowers inline links', () {
    final page = Page.fromJson({
      'width': 1200,
      'height': 800,
      'bands': [0, 960],
      'stateIndex': {
        'focusCard:focus-visible': ['focusCard'],
        'inlineLink:hover': ['inlineLink'],
        'inlineLink:focus-visible': ['inlineLink'],
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'head',
            'tag': 'section',
            'attrs': {'class': 'hero-head'},
            'style': {
              'display': 'grid',
              'grid-template-columns': '1fr 400px',
              'padding-left': 'clamp(20px, 4vw, 56px)',
            },
            'ranges': [
              {
                'min': 0,
                'max': 959,
                'style': {'display': 'block'},
              },
            ],
            'children': [
              {
                'id': 'copyWrap',
                'tag': 'div',
                'style': {'display': 'block'},
                'children': [
                  {
                    'id': 'h1',
                    'tag': 'h1',
                    'style': {'display': 'block', 'margin-bottom': '12px'},
                    'text': {'font-size': '32px', 'color': 'rgb(0, 0, 0)'},
                    'children': [{'text': 'Unique Heading'}],
                  },
                  {
                    'id': 'lead',
                    'tag': 'p',
                    'style': {'display': 'block', 'max-width': 'none'},
                    'ranges': [
                      {
                        'min': 0,
                        'max': 959,
                        'style': {'max-width': '540px'},
                      },
                    ],
                    'text': {'font-size': '16px', 'color': 'rgb(80, 80, 80)'},
                    'children': [
                      {'text': 'Built on '},
                      {
                        'id': 'inlineLink',
                        'tag': 'a',
                        'attrs': {'href': 'https://example.com'},
                        'style': {'display': 'inline', 'text-decoration-line': 'none'},
                        'text': {'color': 'rgb(31, 95, 191)'},
                        'states': {
                          'inlineLink:hover': {
                            'style': {'text-decoration-line': 'underline'},
                          },
                          'inlineLink:focus-visible': {
                            'style': {'outline-style': 'solid', 'outline-width': '2px', 'outline-color': 'rgb(31, 95, 191)'},
                          },
                        },
                        'children': [
                          {
                            'id': 'inlineCode',
                            'tag': 'code',
                            'style': {'display': 'inline'},
                            'text': {'font-family': 'monospace', 'font-size': '14px'},
                            'children': [{'text': 'ui_core'}],
                          },
                        ],
                      },
                      {'text': ' for Flutter.'},
                    ],
                  },
                ],
              },
              {
                'id': 'focusCard',
                'tag': 'div',
                'attrs': {'class': 'focus-card'},
                'style': {'display': 'block', 'padding-top': '16px'},
                'states': {
                  'focusCard:focus-visible': {
                    'style': {'outline-style': 'solid', 'outline-width': '2px', 'outline-color': 'rgb(31, 95, 191)'},
                  },
                },
                'children': [
                  {
                    'id': 'cardBody',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                    'children': [{'text': 'Single focusable card body'}],
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'wave10-demo');

    final emitter = Emitter(
      page,
      Tokens(),
      options: const Options(plain: true, sourceShapeOnly: true, states: true),
    )..lower();
    final code = emitter.render();
    // 1. Shared child subtree across width >= 960 bandFork is emitted once, not duplicated.
    expect('Unique Heading'.allMatches(code).length, 1);
    // 2. Foreground OutlineRing merges in place without duplicating card body.
    expect('Single focusable card body'.allMatches(code).length, 1);
    // 3. Static-bound CSS clamp emits concise .clamp(..., ...).toDouble().
    expect(code, contains('.clamp(20, 56).toDouble()'));
    expect(code, isNot(contains('math.max<double>')));
    // 4. Inline <a><code>ui_core</code></a> lowers to native Text.rich + WidgetSpan.
    expect(code, contains('Text.rich('));
    expect(code, contains('WidgetSpan('));
    expect(code, isNot(contains('InlineFlow(')));
  });

  test('Wave 11: peels ...Body Refs on hover/focus decorations, sizes 100% centered column children, lowers nowrap multi-Expanded rows', () {
    final page = Page.fromJson({
      'width': 390,
      'height': 844,
      'stateIndex': {
        'track:focus-visible': ['track'],
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'shell',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'column', 'width': '390px'},
            'children': [
              {
                'id': 'statusBar',
                'tag': 'div',
                'style': {'display': 'flex', 'padding-left': '24px', 'padding-right': '24px', 'column-gap': '154px'},
                'children': [
                  {
                    'id': 'leftSlot',
                    'tag': 'div',
                    'style': {'display': 'flex', 'flex-direction': 'column', 'flex-grow': '1', 'flex-basis': '0%'},
                    'children': [
                      {
                        'id': 'timeLbl',
                        'tag': 'div',
                        'style': {'display': 'block', 'width': 'fit-content'},
                        'text': {'font-size': '15px', 'white-space': 'nowrap', 'color': 'rgb(0, 0, 0)'},
                        'children': [{'text': '9:41'}],
                      },
                    ],
                  },
                  {
                    'id': 'rightSlot',
                    'tag': 'div',
                    'style': {'display': 'flex', 'flex-direction': 'column', 'flex-grow': '1', 'flex-basis': '0%'},
                    'children': [
                      {
                        'id': 'rightLbl',
                        'tag': 'div',
                        'style': {'display': 'block', 'width': 'fit-content'},
                        'text': {'font-size': '15px', 'white-space': 'nowrap', 'color': 'rgb(0, 0, 0)'},
                        'children': [{'text': '100%'}],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'centerCol',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'align-items': 'center'},
                'children': [
                  {
                    'id': 'divider',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '100%', 'height': '2px', 'background-color': 'rgb(0, 0, 0)'},
                  },
                ],
              },
              {
                'id': 'track',
                'tag': 'div',
                'attrs': {'class': 'carousel-track', 'tabindex': '0'},
                'style': {'display': 'block', 'overflow-x': 'auto'},
                'states': {
                  'track:focus-visible': {
                    'style': {'box-shadow': 'rgb(29, 92, 112) 0px 0px 0px 2px inset'},
                  },
                },
                'children': [
                  {
                    'id': 'trackInner',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                    'children': [{'text': 'Unique Carousel Slide Content'}],
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'wave11-demo');

    final emitter = Emitter(
      page,
      Tokens(),
      options: const Options(plain: true, sourceShapeOnly: true, states: true),
    )..lower();
    final code = emitter.render();
    // 1. Focus-visible inset ring on undecorated base merges in place without duplicating inner subtree.
    expect('Unique Carousel Slide Content'.allMatches(code).length, 1);
    expect(code, isNot(contains('TrackBody')));
    // 2. Non-stretched Column child with width: 100% wraps in SizedBox(width: double.infinity).
    expect(code, contains('width: double.infinity'));
    // 3. Multi-Expanded status bar with fit-content + nowrap children lowers to native Row + Expanded.
    expect(code, contains('Row('));
    expect(code, contains('Expanded('));
    expect(code, isNot(contains('spacing: 154, children: [FlexCell')));
  });

  test('Wave 11: cross-band context.stateOf with different MapX keys stays valid 2-arg stateOf', () {
    final page = Page.fromJson({
      'width': 390,
      'height': 800,
      'breakpoints': [600],
      'stateIndex': {
        'nav:hover': ['nav', 'lbl'],
        'nav:focus-visible': ['nav', 'lbl'],
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'nav',
            'tag': 'a',
            'attrs': {'href': '#top'},
            'style': {'display': 'block'},
            'states': {
              'nav:hover': {
                'style': {'background-color': 'rgb(240, 240, 240)'},
              },
              'nav:focus-visible': {
                'style': {'outline-style': 'solid', 'outline-width': '2px', 'outline-color': 'rgb(0, 0, 255)'},
              },
            },
            'children': [
              {
                'id': 'lbl',
                'tag': 'span',
                'style': {'display': 'block'},
                'text': {'font-size': '14px', 'color': 'rgb(20, 20, 20)'},
                'states': {
                  'nav:hover': {
                    'text': {'color': 'rgb(200, 0, 0)'},
                  },
                },
                'ranges': [
                  {
                    'min': 600,
                    'states': {
                      'nav:hover': {
                        'text': {'color': 'rgb(0, 150, 0)'},
                      },
                      'nav:focus-visible': {
                        'text': {'color': 'rgb(0, 0, 200)'},
                      },
                    },
                  },
                ],
                'children': [{'text': 'Dashboard'}],
              },
            ],
          },
        ],
      },
    }, id: 'wave11-mapx-demo');

    final emitter = Emitter(
      page,
      Tokens(),
      options: const Options(plain: true, sourceShapeOnly: true, states: true),
    )..lower();
    final code = emitter.render();
    // MapX must never be flattened to ListX inside a 3-arg context.stateOf(...) call.
    expect(code, isNot(contains(RegExp(r'context\.stateOf\([^)]*\['))));
  });

  test('Wave 12: scoped local StateOwner drops ID params, factors Pick(context.state) into .bp(), emits dot shorthands, and passes flutter analyze & test', () {
    Map<String, Object?> marqueeItem(int idx, String label) => {
      'id': 'mi$idx',
      'tag': 'li',
      'attrs': {'class': 'marquee-item'},
      'style': {
        'display': 'flex',
        'align-items': 'center',
        'padding-left': '12px',
        'padding-right': '12px',
        'transition-property': 'color',
        'transition-duration': '300ms',
        'transition-timing-function': 'ease',
      },
      'states': {
        'mi$idx:hover': {
          'style': {'transition-property': 'color', 'transition-duration': '300ms'},
        },
      },
      'children': [
        {
          'id': 'sp$idx',
          'tag': 'span',
          'attrs': {'class': 'marquee-label'},
          'style': {
            'display': 'block',
            'transition-property': 'color',
            'transition-duration': '600ms',
            'transition-timing-function': 'ease-out',
          },
          'text': {'font-size': '18px', 'font-weight': '700', 'color': 'rgb(17, 24, 39)'},
          'states': {
            'mi$idx:hover': {
              'style': {'transition-property': 'color', 'transition-duration': '600ms'},
              'text': {'color': 'rgb(255, 91, 55)'},
            },
          },
          'ranges': [
            {'min': 640, 'text': {'font-size': '22px'}},
            {'min': 960, 'text': {'font-size': '28px'}},
            {'min': 1200, 'text': {'font-size': '34px'}},
          ],
          'children': [
            {'text': label},
          ],
        },
      ],
    };

    Map<String, Object?> marqueeList(int copy) => {
      'id': 'list$copy',
      'tag': 'ul',
      'attrs': {'class': 'marquee-list'},
      'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '16px'},
      'children': [
        marqueeItem(copy * 10 + 1, 'Alpha'),
        marqueeItem(copy * 10 + 2, 'Beta'),
        marqueeItem(copy * 10 + 3, 'Gamma'),
      ],
    };

    final page = Page.fromJson({
      'width': 1280,
      'height': 600,
      'bands': [0, 640, 960, 1200],
      'stateIndex': {
        for (final copy in [0, 1])
          for (final i in [1, 2, 3]) 'mi${copy * 10 + i}:hover': ['mi${copy * 10 + i}', 'sp${copy * 10 + i}'],
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'track',
            'tag': 'div',
            'attrs': {'class': 'marquee-track'},
            'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
            'children': [marqueeList(0), marqueeList(1)],
          },
        ],
      },
    }, id: 'wave12-marquee');

    final dir = Directory.systemTemp.createTempSync('h2f_wave12_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cssBox = '${Directory.current.parent.path}/third_party/css_box';
    writePackage(
      [page],
      dir.path,
      name: 'wave12_test',
      cssBox: cssBox,
      cssBoxPath: cssBox,
      options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
    );

    final screen = File('${dir.path}/lib/src/wave12_marquee.dart').readAsStringSync();
    final styles = File('${dir.path}/lib/src/wave12_marquee_styles.dart').readAsStringSync();
    final tokens = File('${dir.path}/lib/src/tokens.dart').readAsStringSync();

    // Local StateOwner drops fake global IDs AND lowers to pure Flutter StatefulWidget!
    expect(screen, contains('const _MarqueeList()'));
    expect(screen, contains('class _MarqueeItem extends StatefulWidget'));
    expect(screen, contains('var _hovered = false;'));
    expect(screen, contains('AnimatedDefaultTextStyle('));
    expect(screen, contains('MouseRegion('));
    expect(screen, isNot(contains('StateOwner(')));
    expect(screen, isNot(contains('CssStates(')));
    expect(screen, isNot(contains("import 'css_states.dart'")));
    expect(styles, isNot(contains("import 'css_states.dart'")));
    expect(File('${dir.path}/lib/src/css_states.dart').existsSync(), isFalse);
    expect(screen, isNot(contains('marqueeItemId')));
    expect(screen, isNot(contains('spanId')));
    expect(screen, isNot(contains('CssState(')));
    // Responsive extensions & .bp(...) + dot shorthands
    expect(tokens, contains('extension ResponsiveContext on BuildContext'));
    expect(tokens, contains('extension ResponsiveWidth on double'));
    expect(styles, contains('.bp('));
    expect(styles, contains('fontWeight: .w700'));
    expect(screen, contains('const .symmetric('));

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: dir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
    final runTest = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
    expect(runTest.exitCode, 0, reason: '${runTest.stdout}\n${runTest.stderr}');
  });

  test('Wave 13: local StateOwners lower to pure StatefulWidgets + Animated*, repeat data deduplicates, and live hover/press tests pass', () {
    Map<String, Object?> card(int n, String title, String href) => {
      'id': 'card$n',
      'tag': 'a',
      'attrs': {'class': 'gallery-card', 'href': href},
      'style': {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '8px',
        'padding-top': '16px',
        'padding-right': '16px',
        'padding-bottom': '16px',
        'padding-left': '16px',
        'background-color': 'rgb(255, 255, 255)',
        'border-top-left-radius': '12px',
        'border-top-right-radius': '12px',
        'border-bottom-right-radius': '12px',
        'border-bottom-left-radius': '12px',
        'cursor': 'pointer',
        'transition-property': 'background-color, transform, opacity',
        'transition-duration': '200ms',
        'transition-timing-function': 'ease',
      },
      'states': {
        'card$n:hover': {
          'style': {
            'background-color': 'rgb(241, 245, 249)',
            'transform': 'translateY(-4px)',
          },
        },
        'card$n:active': {
          'style': {'opacity': '0.8'},
        },
        'card$n:focus-visible': {
          'style': {
            'border-top-width': '2px',
            'border-right-width': '2px',
            'border-bottom-width': '2px',
            'border-left-width': '2px',
            'border-top-style': 'solid',
            'border-right-style': 'solid',
            'border-bottom-style': 'solid',
            'border-left-style': 'solid',
            'border-top-color': 'rgb(37, 99, 235)',
            'border-right-color': 'rgb(37, 99, 235)',
            'border-bottom-color': 'rgb(37, 99, 235)',
            'border-left-color': 'rgb(37, 99, 235)',
          },
        },
        // Unreachable :disabled cursor state on a purely local element must prune cleanly.
        'card$n:disabled': {
          'style': {'cursor': 'default'},
        },
      },
      'children': [
        {
          'id': 'title$n',
          'tag': 'span',
          'attrs': {'class': 'card-title'},
          'style': {
            'display': 'block',
            'transition-property': 'color',
            'transition-duration': '150ms',
            'transition-timing-function': 'ease-out',
          },
          'text': {'font-size': '16px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
          'states': {
            'card$n:hover': {
              'text': {'color': 'rgb(37, 99, 235)'},
            },
          },
          'children': [
            {'text': title},
          ],
        },
      ],
    };

    final page = Page.fromJson({
      'width': 1024,
      'height': 600,
      'bands': [0, 640],
      'stateIndex': {
        for (final n in [1, 2, 3]) ...{
          'card$n:hover': ['card$n', 'title$n'],
          'card$n:active': ['card$n'],
          'card$n:focus-visible': ['card$n'],
          'card$n:disabled': ['card$n'],
        },
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'grid',
            'tag': 'div',
            'attrs': {'class': 'cards-grid'},
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '12px',
            },
            'ranges': [
              {
                'min': 640,
                'style': {
                  'display': 'grid',
                  'grid-template-columns': '1fr 1fr 1fr',
                  'column-gap': '16px',
                  'row-gap': '16px',
                },
              },
            ],
            'children': [
              card(1, 'Alpha', '#alpha'),
              card(2, 'Beta', '#beta'),
              card(3, 'Gamma', '#gamma'),
            ],
          },
        ],
      },
    }, id: 'wave13-cards');

    final dir = Directory.systemTemp.createTempSync('h2f_wave13_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cssBox = '${Directory.current.parent.path}/third_party/css_box';
    writePackage(
      [page],
      dir.path,
      name: 'wave13_test',
      cssBox: cssBox,
      cssBoxPath: cssBox,
      options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
    );

    final screen = File('${dir.path}/lib/src/wave13_cards.dart').readAsStringSync();
    final styles = File('${dir.path}/lib/src/wave13_cards_styles.dart').readAsStringSync();

    // Pure Flutter StatefulWidget + standard implicit animations, ZERO CssStates/StateOwner.
    expect(screen, contains('class _GalleryCard extends StatefulWidget'));
    expect(screen, contains('var _hovered = false;'));
    expect(screen, contains('var _pressed = false;'));
    expect(screen, contains('var _focusVisible = false;'));
    expect(screen, contains('late final _focusNode = FocusNode();'));
    expect(screen, contains('_focusNode.dispose();'));
    expect(screen, contains('MouseRegion('));
    expect(screen, contains('Listener('));
    expect(screen, contains('Focus('));
    expect(screen, contains('AnimatedContainer('));
    expect(screen, contains('AnimatedOpacity('));
    expect(screen, contains('AnimatedDefaultTextStyle('));
    expect(screen, contains('TweenAnimationBuilder<Offset>('));
    expect(screen, isNot(contains('StateOwner(')));
    expect(screen, isNot(contains('CssStates(')));
    expect(screen, isNot(contains("import 'css_states.dart'")));
    expect(styles, isNot(contains("import 'css_states.dart'")));
    expect(File('${dir.path}/lib/src/css_states.dart').existsSync(), isFalse);

    // Mirrors HTML sibling structure directly without synthetic repeat loops.
    expect(screen, isNot(contains('for (final ')));
    expect(RegExp(r'_GalleryCard\(').allMatches(screen).length, greaterThanOrEqualTo(3));

    // Write an interactive widget test verifying hover & press state transitions at runtime.
    File('${dir.path}/test/interactive_state_test.dart').writeAsStringSync('''
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave13_test/wave13_test.dart';

void main() {
  testWidgets('hover and press animate pure Flutter StatefulWidget cards', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 600));
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Wave13Cards()),
    );
    await tester.pumpAndSettle();

    final alpha = find.text('Alpha');
    expect(alpha, findsOneWidget);

    // Hover over Alpha card and settle the 200ms transition.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(alpha));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final animContainer = tester.widget<AnimatedContainer>(
      find.ancestor(of: alpha, matching: find.byType(AnimatedContainer)).first,
    );
    final deco = animContainer.decoration as BoxDecoration;
    expect(deco.color, const Color(0xFFF1F5F9));

    // Press Alpha card and verify AnimatedOpacity target changes to 0.8.
    final press = await tester.startGesture(tester.getCenter(alpha));
    await tester.pump();
    final animOpacity = tester.widget<AnimatedOpacity>(
      find.ancestor(of: alpha, matching: find.byType(AnimatedOpacity)).first,
    );
    expect(animOpacity.opacity, 0.8);
    await press.up();
    await tester.pumpAndSettle();
  });
}
''');

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: dir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
    final runTest = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
    expect(runTest.exitCode, 0, reason: '${runTest.stdout}\n${runTest.stderr}');
  });

  test('Wave 14: standalone & container toggles lower to StatefulWidgets, dark local keys shorten, and StyleDiff.content switches text live', () {
    const svgEmpty =
        '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path d="M5 12h14" fill="none" stroke="currentColor" stroke-width="2"></path></svg>';
    const svgFilled =
        '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path d="M5 12h14" fill="currentColor" stroke="currentColor" stroke-width="2"></path></svg>';

    Map<String, Object?> checkRow(int n, String title, String qty) => {
      'id': 'row$n',
      'tag': 'label',
      'attrs': {'class': 'check-row'},
      'style': {
        'display': 'flex',
        'flex-direction': 'row',
        'align-items': 'center',
        'column-gap': '10px',
        'padding-top': '10px',
        'padding-right': '12px',
        'padding-bottom': '10px',
        'padding-left': '12px',
        'background-color': 'rgb(255, 255, 255)',
        'border-top-left-radius': '10px',
        'border-top-right-radius': '10px',
        'border-bottom-right-radius': '10px',
        'border-bottom-left-radius': '10px',
        'cursor': 'pointer',
        'transition-property': 'background-color',
        'transition-duration': '160ms',
        'transition-timing-function': 'ease',
      },
      'states': {
        'row$n:hover': {
          'style': {'background-color': 'rgb(248, 250, 252)'},
        },
        'inp$n:checked': {
          'style': {'background-color': 'rgb(227, 238, 230)'},
        },
      },
      'children': [
        {
          'id': 'inp$n',
          'tag': 'input',
          'attrs': {'type': 'checkbox', 'class': 'check-input'},
          'style': {'display': 'none'},
          'children': const <Object>[],
        },
        {
          'id': 'body$n',
          'tag': 'div',
          'attrs': {'class': 'check-body'},
          'style': {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center', 'column-gap': '8px'},
          'children': [
            {
              'id': 'box$n',
              'tag': 'span',
              'attrs': {'class': 'check-box'},
              'style': {
                'display': 'flex',
                'align-items': 'center',
                'justify-content': 'center',
                'width': '20px',
                'height': '20px',
                'background-color': 'rgb(255, 255, 255)',
                'border-top-left-radius': '6px',
                'border-top-right-radius': '6px',
                'border-bottom-right-radius': '6px',
                'border-bottom-left-radius': '6px',
                'transition-property': 'background-color',
                'transition-duration': '160ms',
                'transition-timing-function': 'ease',
              },
              'states': {
                'row$n:hover': {
                  'style': {'background-color': 'rgb(241, 245, 249)'},
                },
                'inp$n:checked': {
                  'style': {'background-color': 'rgb(22, 163, 74)'},
                },
              },
              'children': [
                {
                  'id': 'ico$n',
                  'tag': 'svg',
                  'attrs': {'class': 'check-ico'},
                  'style': {'display': 'block', 'width': '14px', 'height': '14px'},
                  'text': {'color': 'rgb(15, 23, 42)'},
                  'svg': svgEmpty,
                  'states': {
                    'inp$n:checked': {
                      'svg': svgFilled,
                      'text': {'color': 'rgb(255, 255, 255)'},
                    },
                  },
                },
              ],
            },
            {
              'id': 'lbl$n',
              'tag': 'span',
              'attrs': {'class': 'check-label'},
              'style': {'display': 'block'},
              'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
              'states': {
                'inp$n:checked': {
                  'text': {'color': 'rgb(100, 116, 139)', 'text-decoration-line': 'line-through'},
                },
              },
              'children': [
                {'text': title},
              ],
            },
            {
              'id': 'qty$n',
              'tag': 'span',
              'attrs': {'class': 'check-qty'},
              'style': {'display': 'block'},
              'text': {'font-size': '13px', 'color': 'rgb(71, 85, 105)'},
              'children': [
                {'text': qty},
              ],
            },
          ],
        },
      ],
    };

    Map<String, Object?> favBtn(int n, String label) => {
      'id': 'fav$n',
      'tag': 'label',
      'attrs': {'class': 'fav-btn'},
      'style': {
        'display': 'inline-flex',
        'align-items': 'center',
        'column-gap': '6px',
        'padding-top': '8px',
        'padding-right': '12px',
        'padding-bottom': '8px',
        'padding-left': '12px',
        'background-color': 'rgb(241, 245, 249)',
        'border-top-left-radius': '999px',
        'border-top-right-radius': '999px',
        'border-bottom-right-radius': '999px',
        'border-bottom-left-radius': '999px',
        'cursor': 'pointer',
        'transition-property': 'background-color',
        'transition-duration': '160ms',
        'transition-timing-function': 'ease',
      },
      'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
      'states': {
        'scheme:dark': {
          'style': {'background-color': 'rgb(30, 41, 59)'},
          'text': {'color': 'rgb(248, 250, 252)'},
        },
        'fav$n:hover': {
          'style': {'background-color': 'rgb(226, 232, 240)'},
        },
        'scheme:dark fav$n:hover': {
          'style': {'background-color': 'rgb(51, 65, 85)'},
        },
        'favIn$n:checked': {
          'style': {'background-color': 'rgb(217, 66, 11)'},
          'text': {'color': 'rgb(255, 255, 255)'},
        },
        'scheme:dark favIn$n:checked': {
          'style': {'background-color': 'rgb(255, 107, 53)'},
          'text': {'color': 'rgb(255, 255, 255)'},
        },
      },
      'children': [
        {
          'id': 'favIn$n',
          'tag': 'input',
          'attrs': {'type': 'checkbox'},
          'style': {'display': 'none'},
          'children': const <Object>[],
        },
        {'text': label},
      ],
    };

    // Part A: standalone toggles + container checkbox rows (100% pure Flutter, ZERO CssStates!)
    final localPage = Page.fromJson({
      'width': 900,
      'height': 600,
      'stateIndex': {
        'scheme:dark': ['fav1', 'fav2'],
        for (final n in [1, 2]) ...{
          'row$n:hover': ['row$n', 'box$n'],
          'inp$n:checked': ['row$n', 'box$n', 'ico$n', 'lbl$n'],
          'fav$n:hover': ['fav$n'],
          'scheme:dark fav$n:hover': ['fav$n'],
          'favIn$n:checked': ['fav$n'],
          'scheme:dark favIn$n:checked': ['fav$n'],
        },
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'wrap',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
            'children': [
              checkRow(1, 'Flour', '250g'),
              checkRow(2, 'Salt', '5g'),
              favBtn(1, 'Bookmark A'),
              favBtn(2, 'Bookmark B'),
            ],
          },
        ],
      },
    }, id: 'wave14-local');

    // Part B: radio tabs switching live text content + bar height (like Steps/Calories/Minutes)
    final chartPage = Page.fromJson({
      'width': 900,
      'height': 400,
      'stateIndex': {
        'r1:not(:checked)': ['tab1'],
        'r2:checked': ['tab2', 'kpiVal', 'kpiSub', 'bar1'],
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'r1',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'metric', 'id': 'm1', 'checked': ''},
            'style': {'display': 'none'},
            'children': const <Object>[],
          },
          {
            'id': 'r2',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'metric', 'id': 'm2'},
            'style': {'display': 'none'},
            'children': const <Object>[],
          },
          {
            'id': 'seg',
            'tag': 'div',
            'attrs': {'role': 'group', 'class': 'seg'},
            'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
            'children': [
              {
                'id': 'tab1',
                'tag': 'label',
                'attrs': {'for': 'm1'},
                'style': {'display': 'block', 'padding-top': '6px', 'padding-bottom': '6px', 'background-color': 'rgb(15, 23, 42)'},
                'text': {'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                'states': {
                  'r1:not(:checked)': {
                    'style': {'background-color': 'rgb(226, 232, 240)'},
                    'text': {'color': 'rgb(15, 23, 42)'},
                  },
                },
                'children': [
                  {'text': 'Steps'},
                ],
              },
              {
                'id': 'tab2',
                'tag': 'label',
                'attrs': {'for': 'm2'},
                'style': {'display': 'block', 'padding-top': '6px', 'padding-bottom': '6px', 'background-color': 'rgb(226, 232, 240)'},
                'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
                'states': {
                  'r2:checked': {
                    'style': {'background-color': 'rgb(15, 23, 42)'},
                    'text': {'color': 'rgb(255, 255, 255)'},
                  },
                },
                'children': [
                  {'text': 'Calories'},
                ],
              },
            ],
          },
          {
            'id': 'kpiVal',
            'tag': 'span',
            'style': {'display': 'block'},
            'text': {'font-size': '28px', 'font-weight': '700', 'color': 'rgb(15, 23, 42)'},
            'states': {
              'r2:checked': {'content': '560'},
            },
            'children': [
              {'text': '8,240'},
            ],
          },
          {
            'id': 'kpiSub',
            'tag': 'span',
            'style': {'display': 'block'},
            'text': {'font-size': '14px', 'color': 'rgb(71, 85, 105)'},
            'states': {
              'r2:checked': {'content': 'active kcal a day'},
            },
            'children': [
              {'text': 'steps a day'},
            ],
          },
          {
            'id': 'bar1',
            'tag': 'div',
            'style': {'display': 'block', 'width': '24px', 'height': '80px', 'background-color': 'rgb(217, 66, 11)'},
            'states': {
              'r2:checked': {
                'style': {'height': '40px', 'background-color': 'rgb(22, 163, 74)'},
              },
            },
            'children': const <Object>[],
          },
        ],
      },
    }, id: 'wave14-chart');

    final dir = Directory.systemTemp.createTempSync('h2f_wave14_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cssBox = '${Directory.current.parent.path}/third_party/css_box';
    writePackage(
      [localPage, chartPage],
      dir.path,
      name: 'wave14_test',
      cssBox: cssBox,
      cssBoxPath: cssBox,
      options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
    );

    final localScreen = File('${dir.path}/lib/src/wave14_local.dart').readAsStringSync();
    final localStyles = File('${dir.path}/lib/src/wave14_local_styles.dart').readAsStringSync();
    final chartScreen = File('${dir.path}/lib/src/wave14_chart.dart').readAsStringSync();

    // Local toggles & checkbox rows: 100% pure Flutter StatefulWidgets, ZERO CssStates/StateOwner/StateToggle/Id params!
    expect(localScreen, contains('class _CheckRow extends StatefulWidget'));
    expect(localScreen, contains('var _checked = false;'));
    expect(localScreen, contains('class _FavBtn extends StatefulWidget'));
    expect(localScreen, contains('GestureDetector('));
    expect(chartScreen, isNot(contains('CssStates(')));
    expect(File('${dir.path}/lib/src/css_states.dart').existsSync(), isFalse);
    expect(localScreen, isNot(contains('StateOwner(')));
    expect(localScreen, isNot(contains('StateToggle(')));
    expect(localScreen, isNot(contains('CssStates(')));
    expect(localScreen, isNot(contains("import 'css_states.dart'")));
    expect(localStyles, isNot(contains("import 'css_states.dart'")));
    expect(localScreen, isNot(contains('rowId')));
    expect(localScreen, isNot(contains('inpId')));
    expect(localScreen, isNot(contains('favId')));

    // Chart screen switches text via StyleDiff.content!
    expect(chartScreen, contains("'8,240'"));
    expect(chartScreen, contains("'560'"));
    expect(chartScreen, contains("'active kcal a day'"));

    File('${dir.path}/test/wave14_interactive_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave14_test/wave14_test.dart';

void main() {
  testWidgets('checkbox row & toggle button mutate independently via setState', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 600));
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Wave14Local()),
    );
    await tester.pumpAndSettle();

    final flour = find.text('Flour');
    final salt = find.text('Salt');
    final favA = find.text('Bookmark A');

    // Tap Flour row -> its outer AnimatedContainer becomes checked green; Salt stays white.
    await tester.tap(flour);
    await tester.pumpAndSettle();
    final flourDeco = tester
        .widget<AnimatedContainer>(find.ancestor(of: flour, matching: find.byType(AnimatedContainer)).first)
        .decoration as BoxDecoration;
    final saltDeco = tester
        .widget<AnimatedContainer>(find.ancestor(of: salt, matching: find.byType(AnimatedContainer)).first)
        .decoration as BoxDecoration;
    expect(flourDeco.color, const Color(0xFFE3EEE6));
    expect(saltDeco.color, const Color(0xFFFFFFFF));

    // Tap Bookmark A -> turns accent orange.
    await tester.tap(favA);
    await tester.pumpAndSettle();
    final favDeco = tester
        .widget<AnimatedContainer>(find.ancestor(of: favA, matching: find.byType(AnimatedContainer)).first)
        .decoration as BoxDecoration;
    expect(favDeco.color, const Color(0xFFD9420B));
  });

  testWidgets('segmented tab click switches chart KPI text and bar style', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 400));
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Wave14Chart()),
    );
    await tester.pumpAndSettle();

    expect(find.text('8,240'), findsOneWidget);
    expect(find.text('steps a day'), findsOneWidget);
    expect(find.text('560'), findsNothing);

    await tester.tap(find.text('Calories'));
    await tester.pumpAndSettle();

    expect(find.text('560'), findsOneWidget);
    expect(find.text('active kcal a day'), findsOneWidget);
    expect(find.text('8,240'), findsNothing);

    await tester.tap(find.text('Steps'));
    await tester.pumpAndSettle();

    expect(find.text('8,240'), findsOneWidget);
    expect(find.text('560'), findsNothing);
  });
}
''');

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: dir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
    final runTest = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
    expect(runTest.exitCode, 0, reason: '${runTest.stdout}\n${runTest.stderr}');
  });

  test('Wave 15: dark compound layering, disjoint checkbox merge, focusVisible/InlineFlow forwarding, and self-contained radio groups lower to pure Flutter StatefulWidgets', () {
    // 1) Dark-mode nested hover card + inner button: dark card hover border stays dark
    //    when hovering the inner button (never leaking light border) and both lower to StatefulWidgets.
    Map<String, Object?> darkCard(int n, String title, String action) => {
      'id': 'dcard$n',
      'tag': 'div',
      'attrs': {'class': 'workout-card'},
      'style': {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '8px',
        'padding-top': '14px',
        'padding-right': '14px',
        'padding-bottom': '14px',
        'padding-left': '14px',
        'background-color': 'rgb(255, 255, 255)',
        'border-top-width': '1px',
        'border-right-width': '1px',
        'border-bottom-width': '1px',
        'border-left-width': '1px',
        'border-top-style': 'solid',
        'border-right-style': 'solid',
        'border-bottom-style': 'solid',
        'border-left-style': 'solid',
        'border-top-color': 'rgb(220, 224, 230)',
        'border-right-color': 'rgb(220, 224, 230)',
        'border-bottom-color': 'rgb(220, 224, 230)',
        'border-left-color': 'rgb(220, 224, 230)',
        'border-top-left-radius': '12px',
        'border-top-right-radius': '12px',
        'border-bottom-right-radius': '12px',
        'border-bottom-left-radius': '12px',
      },
      'states': {
        'scheme:dark': {
          'style': {
            'background-color': 'rgb(20, 22, 28)',
            'border-top-color': 'rgb(40, 44, 52)',
            'border-right-color': 'rgb(40, 44, 52)',
            'border-bottom-color': 'rgb(40, 44, 52)',
            'border-left-color': 'rgb(40, 44, 52)',
          },
        },
        'dcard$n:hover': {
          'style': {
            'border-top-color': 'rgb(204, 208, 217)',
            'border-right-color': 'rgb(204, 208, 217)',
            'border-bottom-color': 'rgb(204, 208, 217)',
            'border-left-color': 'rgb(204, 208, 217)',
          },
        },
        'scheme:dark dcard$n:hover': {
          'style': {
            'background-color': 'rgb(20, 22, 28)',
            'border-top-color': 'rgb(54, 59, 71)',
            'border-right-color': 'rgb(54, 59, 71)',
            'border-bottom-color': 'rgb(54, 59, 71)',
            'border-left-color': 'rgb(54, 59, 71)',
          },
        },
      },
      'children': [
        {
          'id': 'dctitle$n',
          'tag': 'span',
          'style': {'display': 'block'},
          'text': {'font-size': '15px', 'color': 'rgb(20, 22, 28)'},
          'states': {
            'scheme:dark': {'text': {'color': 'rgb(241, 242, 245)'}},
          },
          'children': [{'text': title}],
        },
        {
          'id': 'dbtn$n',
          'tag': 'button',
          'attrs': {'class': 'action-btn', 'type': 'button'},
          'style': {
            'display': 'inline-flex',
            'padding-top': '6px',
            'padding-right': '10px',
            'padding-bottom': '6px',
            'padding-left': '10px',
            'background-color': 'rgb(240, 242, 246)',
            'cursor': 'pointer',
          },
          'text': {'font-size': '13px', 'color': 'rgb(20, 22, 28)'},
          'states': {
            'scheme:dark': {
              'style': {'background-color': 'rgb(34, 38, 46)'},
              'text': {'color': 'rgb(241, 242, 245)'},
            },
            'dbtn$n:hover': {
              'style': {'background-color': 'rgb(220, 224, 232)'},
            },
            'scheme:dark dbtn$n:hover': {
              'style': {'background-color': 'rgb(52, 58, 70)'},
            },
          },
          'children': [{'text': action}],
        },
      ],
    };

    // 2) Label chip with visually-hidden <input type="checkbox"> that owns disjoint :active
    //    (plus nested checkbox StateToggle) and switches child widget with transition timing.
    Map<String, Object?> filterChip(int n, String label) => {
      'id': 'chip$n',
      'tag': 'label',
      'attrs': {'class': 'filter-chip'},
      'style': {
        'display': 'inline-flex',
        'align-items': 'center',
        'padding-top': '6px',
        'padding-right': '12px',
        'padding-bottom': '6px',
        'padding-left': '12px',
        'background-color': 'rgb(245, 242, 236)',
        'border-top-left-radius': '999px',
        'border-top-right-radius': '999px',
        'border-bottom-right-radius': '999px',
        'border-bottom-left-radius': '999px',
        'cursor': 'pointer',
        'transition-property': 'background-color',
        'transition-duration': '180ms',
        'transition-timing-function': 'ease',
      },
      'states': {
        'chip$n:hover': {'style': {'background-color': 'rgb(235, 230, 220)'}},
        'cinp$n:checked': {'style': {'background-color': 'rgb(26, 92, 68)'}},
      },
      'children': [
        {
          'id': 'cinp$n',
          'tag': 'input',
          'attrs': {'type': 'checkbox', 'class': 'chip-input'},
          'style': {'display': 'block', 'width': '1px', 'height': '1px', 'opacity': '0', 'cursor': 'pointer'},
          'states': {
            'cinp$n:active': {'style': {'opacity': '0'}},
          },
          'children': const <Object>[],
        },
        {
          'id': 'ctxt$n',
          'tag': 'span',
          'style': {'display': 'block', 'transition-property': 'color', 'transition-duration': '180ms', 'transition-timing-function': 'ease'},
          'text': {'font-size': '13px', 'color': 'rgb(28, 36, 44)'},
          'states': {
            'cinp$n:checked': {'text': {'color': 'rgb(255, 255, 255)'}},
          },
          'children': [{'text': label}],
        },
      ],
    };

    // 3) Repeated link card with child reading :focus-visible (parameter forwarding) +
    //    animated InlineFlow heading.
    Map<String, Object?> storyLink(int n, String title) => {
      'id': 'slink$n',
      'tag': 'a',
      'attrs': {'class': 'story-link', 'href': '#story-$n'},
      'style': {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '6px',
        'cursor': 'pointer',
        'transition-property': 'opacity',
        'transition-duration': '200ms',
        'transition-timing-function': 'ease',
      },
      'states': {
        'slink$n:active': {'style': {'opacity': '0.8'}},
      },
      'children': [
        {
          'id': 'smedia$n',
          'tag': 'div',
          'attrs': {'class': 'story-media'},
          'style': {
            'display': 'flex',
            'flex-direction': 'column',
            'padding-top': '10px',
            'padding-right': '10px',
            'padding-bottom': '10px',
            'padding-left': '10px',
            'background-color': 'rgb(233, 227, 214)',
            'border-top-left-radius': '12px',
            'border-top-right-radius': '12px',
            'border-bottom-right-radius': '12px',
            'border-bottom-left-radius': '12px',
            'transition-property': 'background-color, transform',
            'transition-duration': '250ms',
            'transition-timing-function': 'ease',
          },
          'states': {
            'slink$n:focus-visible': {'style': {'background-color': 'rgb(255, 232, 224)'}},
            'slink$n:hover': {'style': {'transform': 'scale(1.03)'}},
          },
          'children': [
            {
              'id': 'shead$n',
              'tag': 'p',
              'attrs': {'class': 'story-heading'},
              'style': {'display': 'block', 'transition-property': 'color', 'transition-duration': '200ms', 'transition-timing-function': 'ease'},
              'text': {'font-size': '15px', 'color': 'rgb(22, 20, 15)'},
              'states': {
                'slink$n:hover': {'text': {'color': 'rgb(210, 60, 27)'}},
              },
              'children': [
                {'text': '$title '},
                {
                  'id': 'sstrong$n',
                  'tag': 'span',
                  'style': {
                    'display': 'inline-block',
                    'padding-left': '4px',
                    'padding-right': '4px',
                    'background-color': 'rgb(255, 240, 232)',
                  },
                  'text': {'font-size': '15px', 'font-weight': '700', 'color': 'rgb(22, 20, 15)'},
                  'children': [{'text': 'featured'}],
                },
              ],
            },
          ],
        },
      ],
    };

    // 4) Self-contained radio group inside an extracted component widget (progressive
    //    `input:checked ~ label` rating-style selector): lowers completely to
    //    `var _selected = 0;` + GestureDetector (ZERO CssStates!).
    Map<String, Object?> radioGroup(int g) => {
      'id': 'rgrp$g',
      'tag': 'section',
      'attrs': {'class': 'size-picker'},
      'style': {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '6px',
        'padding-top': '10px',
        'padding-right': '10px',
        'padding-bottom': '10px',
        'padding-left': '10px',
        'background-color': 'rgb(250, 250, 252)',
      },
      'children': [
        {
          'id': 'rhdr$g',
          'tag': 'h3',
          'style': {'display': 'block'},
          'text': {'font-size': '14px', 'font-weight': '600', 'color': 'rgb(20, 22, 28)'},
          'children': [{'text': 'Choose size'}],
        },
        {
          'id': 'rrow$g',
          'tag': 'div',
          'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
          'children': [
            for (final (idx, lbl) in [(0, 'S'), (1, 'M'), (2, 'L'), (3, 'XL'), (4, '2XL')])
              {
                'id': 'rlbl${g}_$idx',
                'tag': 'label',
                'style': {
                  'display': 'block',
                  'padding-top': '4px',
                  'padding-right': '8px',
                  'padding-bottom': '4px',
                  'padding-left': '8px',
                  'background-color': idx == 0 ? 'rgb(20, 22, 28)' : 'rgb(238, 240, 244)',
                  'border-top-left-radius': '6px',
                  'border-top-right-radius': '6px',
                  'border-bottom-right-radius': '6px',
                  'border-bottom-left-radius': '6px',
                  'cursor': 'pointer',
                  'transition-property': 'background-color',
                  'transition-duration': '150ms',
                  'transition-timing-function': 'ease',
                },
                'text': {'font-size': '13px', 'color': idx == 0 ? 'rgb(255, 255, 255)' : 'rgb(20, 22, 28)'},
                'states': {
                  if (idx == 0)
                    'rinp${g}_0:not(:checked)': {
                      'style': {'background-color': 'rgb(238, 240, 244)'},
                      'text': {'color': 'rgb(20, 22, 28)'},
                    }
                  else
                    for (var k = idx; k <= 4; k++)
                      'rinp${g}_$k:checked': {
                        'style': {'background-color': 'rgb(20, 22, 28)'},
                        'text': {'color': 'rgb(255, 255, 255)'},
                      },
                },
                'children': [
                  {
                    'id': 'rinp${g}_$idx',
                    'tag': 'input',
                    'attrs': {
                      'type': 'radio',
                      'name': 'sz$g',
                      if (idx == 0) 'checked': '',
                    },
                    'style': {'display': 'none'},
                    'children': const <Object>[],
                  },
                  {'text': '$lbl $g'},
                ],
              },
          ],
        },
      ],
    };

    final page = Page.fromJson({
      'width': 900,
      'height': 700,
      'bands': [0],
      'stateIndex': {
        'scheme:dark': ['dcard1', 'dcard2', 'dctitle1', 'dctitle2', 'dbtn1', 'dbtn2'],
        for (final n in [1, 2]) ...{
          'dcard$n:hover': ['dcard$n'],
          'scheme:dark dcard$n:hover': ['dcard$n'],
          'dbtn$n:hover': ['dbtn$n'],
          'scheme:dark dbtn$n:hover': ['dbtn$n'],
          'scheme:dark dcard$n:hover dbtn$n:hover': ['dcard$n', 'dbtn$n'],
          'chip$n:hover': ['chip$n'],
          'cinp$n:active': ['cinp$n'],
          'cinp$n:checked': ['chip$n', 'ctxt$n'],
          'slink$n:active': ['slink$n'],
          'slink$n:hover': ['smedia$n', 'shead$n'],
          'slink$n:focus-visible': ['smedia$n'],
        },
        for (final g in [1]) ...{
          'rinp${g}_0:not(:checked)': ['rlbl${g}_0'],
          'rinp${g}_1:checked': ['rlbl${g}_1'],
          'rinp${g}_2:checked': ['rlbl${g}_1', 'rlbl${g}_2'],
          'rinp${g}_3:checked': ['rlbl${g}_1', 'rlbl${g}_2', 'rlbl${g}_3'],
          'rinp${g}_4:checked': ['rlbl${g}_1', 'rlbl${g}_2', 'rlbl${g}_3', 'rlbl${g}_4'],
        },
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '16px'},
        'children': [
          {
            'id': 'sec1',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
            'children': [darkCard(1, 'Tempo Run', 'Start'), darkCard(2, 'Mobility', 'Book')],
          },
          {
            'id': 'sec2',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '10px'},
            'children': [filterChip(1, 'Coastal'), filterChip(2, 'Mountain')],
          },
          {
            'id': 'sec3',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
            'children': [storyLink(1, 'Alpha'), storyLink(2, 'Beta')],
          },
          radioGroup(1),
        ],
      },
    }, id: 'wave15-lowering');

    final dir = Directory.systemTemp.createTempSync('h2f_wave15_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cssBox = '${Directory.current.parent.path}/third_party/css_box';
    writePackage(
      [page],
      dir.path,
      name: 'wave15_test',
      cssBox: cssBox,
      cssBoxPath: cssBox,
      options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
    );

    final screen = File('${dir.path}/lib/src/wave15_lowering.dart').readAsStringSync();
    final styles = File('${dir.path}/lib/src/wave15_lowering_styles.dart').readAsStringSync();

    // 1) Dark-mode nested hover pruned cleanly — no light-border leakage, zero dark compound keys!
    expect(screen, isNot(contains('scheme:dark ')));
    expect(styles, isNot(contains('scheme:dark ')));
    expect(screen, isNot(contains('dcard')));
    expect(screen, isNot(contains('dbtn')));
    // 2) Disjoint checkbox flags + nested duplicate StateToggle lowered cleanly!
    expect(screen, contains('class _FilterChip extends StatefulWidget'));
    expect(screen, contains('var _checked = false;'));
    // 3) Forwarded :focus-visible uses `isFocusVisible` (no collision) + animated InlineFlow uses TweenAnimationBuilder<TextStyle>!
    expect(screen, contains('isFocusVisible'));
    expect(screen, contains('TweenAnimationBuilder<TextStyle>('));
    // 4) Self-contained radio group lowers to `var _selected = 0;` + GestureDetector, ZERO CssStates/StateOwner/css_states.dart!
    expect(screen, contains('var _selected = 0;'));
    expect(screen, isNot(contains('StateOwner(')));
    expect(screen, isNot(contains('StateToggle(')));
    expect(screen, isNot(contains('CssStates(')));
    expect(screen, isNot(contains("import 'css_states.dart'")));
    expect(styles, isNot(contains("import 'css_states.dart'")));
    expect(File('${dir.path}/lib/src/css_states.dart').existsSync(), isFalse);

    File('${dir.path}/test/wave15_live_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave15_test/wave15_test.dart';

void main() {
  testWidgets('checkbox chip and self-contained radio group toggle live with zero CssStates', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Wave15Lowering()),
    );
    await tester.pumpAndSettle();

    // Chip toggle (merged disjoint <input> press/checked onto <label>).
    final coastal = find.text('Coastal');
    await tester.tap(coastal);
    await tester.pumpAndSettle();
    final coastalDeco = tester
        .widget<AnimatedContainer>(find.ancestor(of: coastal, matching: find.byType(AnimatedContainer)).first)
        .decoration as BoxDecoration;
    expect(coastalDeco.color, const Color(0xFF1A5C44));

    // Self-contained radio group: S 1 starts selected (dark), M 1 unselected (grey).
    Color? optColor(String label) {
      final ac = tester.widget<AnimatedContainer>(
        find.ancestor(of: find.text(label), matching: find.byType(AnimatedContainer)).first,
      );
      return (ac.decoration as BoxDecoration?)?.color;
    }
    expect(optColor('S 1'), const Color(0xFF14161C));
    expect(optColor('M 1'), const Color(0xFFEEF0F4));

    // Tap M 1 -> M 1 turns dark, S 1 turns grey!
    await tester.tap(find.text('M 1'));
    await tester.pumpAndSettle();
    expect(optColor('S 1'), const Color(0xFFEEF0F4));
    expect(optColor('M 1'), const Color(0xFF14161C));

    // Tap L 1 -> both M 1 and L 1 turn dark (progressive selector), S 1 stays grey!
    await tester.tap(find.text('L 1'));
    await tester.pumpAndSettle();
    expect(optColor('S 1'), const Color(0xFFEEF0F4));
    expect(optColor('M 1'), const Color(0xFF14161C));
    expect(optColor('L 1'), const Color(0xFF14161C));
  });
}
''');

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: dir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
    final runTest = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
    expect(runTest.exitCode, 0, reason: '${runTest.stdout}\n${runTest.stderr}');
  });

  test('Wave 16: expanded Row/Column lowering, animated OuterShadow StatefulWidgets, and local details disclosures pass live Flutter tests', () {
    Map<String, Object?> shadowCard(int n, String label) => {
      'id': 'scard$n',
      'tag': 'a',
      'attrs': {'class': 'shadow-card', 'href': '#item$n'},
      'style': {
        'display': 'flex',
        'flex-direction': 'column',
        'width': '160px',
        'height': '80px',
        'padding-top': '12px',
        'padding-right': '14px',
        'padding-bottom': '12px',
        'padding-left': '14px',
        'border-top-left-radius': '12px',
        'border-top-right-radius': '12px',
        'border-bottom-right-radius': '12px',
        'border-bottom-left-radius': '12px',
        'box-shadow': 'rgba(14, 26, 43, 0.08) 0px 2px 6px 0px',
        'cursor': 'pointer',
        'transition-property': 'box-shadow',
        'transition-duration': '240ms',
        'transition-timing-function': 'ease',
      },
      'states': {
        'scard$n:hover': {
          'style': {
            'box-shadow': 'rgba(8, 30, 44, 0.35) 0px 14px 28px 0px',
          },
        },
      },
      'children': [
        {
          'id': 'scard_title$n',
          'tag': 'span',
          'style': {'display': 'block'},
          'text': {'font-size': '15px', 'font-weight': '600', 'color': 'rgb(20, 33, 43)'},
          'children': [
            {'text': label},
          ],
        },
      ],
    };

    Map<String, Object?> faqItem(int n, String q, String a, {required bool open}) {
      final key = open ? 'faq$n:not(:open)' : 'faq$n:open';
      return {
        'id': 'faq$n',
        'tag': 'details',
        'attrs': {'class': 'faq-item', if (open) 'open': ''},
        'style': {
          'display': 'block',
          'border-bottom-width': '1px',
          'border-bottom-style': 'solid',
          'border-bottom-color': 'rgb(221, 221, 221)',
        },
        'states': {
          key: {
            'attrs': open ? <String, String?>{'open': null} : <String, String?>{'open': ''},
          },
        },
        'children': [
          {
            'id': 'sum$n',
            'tag': 'summary',
            'attrs': {'class': 'faq-summary'},
            'style': {
              'display': 'flex',
              'flex-direction': 'row',
              'justify-content': 'space-between',
              'align-items': 'center',
              'padding-top': '12px',
              'padding-bottom': '12px',
              'cursor': 'pointer',
              'transition-property': 'color',
              'transition-duration': '150ms',
              'transition-timing-function': 'ease',
            },
            'text': {'font-size': '16px', 'font-weight': '700', 'color': 'rgb(20, 33, 43)'},
            'states': {
              'sum$n:hover': {
                'text': {'color': 'rgb(14, 90, 107)'},
              },
            },
            'children': [
              {
                'id': 'qtxt$n',
                'tag': 'span',
                'style': {'display': 'block'},
                'text': {'font-size': '16px', 'font-weight': '700', 'color': 'rgb(20, 33, 43)'},
                'states': {
                  'sum$n:hover': {
                    'text': {'color': 'rgb(14, 90, 107)'},
                  },
                },
                'children': [
                  {'text': q},
                ],
              },
              {
                'id': 'ico$n',
                'tag': 'span',
                'attrs': {'class': 'faq-icon'},
                'style': {
                  'display': 'flex',
                  'align-items': 'center',
                  'justify-content': 'center',
                  'width': '28px',
                  'height': '28px',
                  'border-top-left-radius': '14px',
                  'border-top-right-radius': '14px',
                  'border-bottom-right-radius': '14px',
                  'border-bottom-left-radius': '14px',
                  'background-color': open ? 'rgb(14, 90, 107)' : 'rgb(243, 235, 222)',
                  'transform': open ? 'matrix(0.707107, 0.707107, -0.707107, 0.707107, 0, 0)' : 'none',
                  'transition-property': 'transform, background-color',
                  'transition-duration': '250ms',
                  'transition-timing-function': 'ease',
                },
                'states': {
                  key: {
                    'style': {
                      'background-color': open ? 'rgb(243, 235, 222)' : 'rgb(14, 90, 107)',
                      'transform': open ? 'none' : 'matrix(0.707107, 0.707107, -0.707107, 0.707107, 0, 0)',
                    },
                  },
                  'sum$n:hover': {
                    'style': {
                      'background-color': 'rgb(230, 216, 193)',
                    },
                  },
                },
                'children': [
                  {
                    'id': 'plus$n',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'text': {'font-size': '14px', 'color': open ? 'rgb(255, 255, 255)' : 'rgb(20, 33, 43)'},
                    'children': [
                      {'text': '+'},
                    ],
                  },
                ],
              },
            ],
          },
          {
            'id': 'ans$n',
            'tag': 'div',
            'attrs': {'class': 'faq-body'},
            'style': {
              'display': 'block',
              'max-width': '340px',
              'padding-bottom': '12px',
            },
            'children': [
              {
                'id': 'ansp$n',
                'tag': 'p',
                'style': {'display': 'block'},
                'text': {'font-size': '14px', 'color': 'rgb(58, 72, 83)'},
                'children': [
                  {'text': a},
                ],
              },
            ],
          },
        ],
      };
    }

    final page = Page.fromJson({
      'width': 400,
      'height': 900,
      'bands': [0],
      'stateIndex': {
        for (var i = 1; i <= 2; i++) 'scard$i:hover': ['scard$i'],
        for (var i = 1; i <= 4; i++) 'sum$i:hover': ['sum$i', 'qtxt$i', 'ico$i'],
        'faq1:not(:open)': ['faq1', 'ico1'],
        'faq2:open': ['faq2', 'ico2'],
        'faq3:open': ['faq3', 'ico3'],
        'faq4:open': ['faq4', 'ico4'],
      },
      'openers': {
        'faq1:not(:open)': ['sum1'],
        'faq2:open': ['sum2'],
        'faq3:open': ['sum3'],
        'faq4:open': ['sum4'],
      },
      'closers': {
        'faq1:not(:open)': ['sum1'],
        'faq2:open': ['sum2'],
        'faq3:open': ['sum3'],
        'faq4:open': ['sum4'],
      },
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'wrap',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '16px',
              'padding-top': '16px',
              'padding-right': '16px',
              'padding-bottom': '16px',
              'padding-left': '16px',
            },
            'children': [
              // 1) Content-tall column with inert flex-grow + stated-width (> 240px) child.
          {
            'id': 'inert_col',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
            'children': [
              {
                'id': 'inert_item',
                'tag': 'div',
                'style': {'display': 'block', 'flex-grow': '1', 'width': '300px'},
                'text': {'font-size': '14px', 'color': 'rgb(20, 33, 43)'},
                'children': [
                  {'text': 'Auto-basis growing block'},
                ],
              },
            ],
          },
          // 2) Fixed-height column with nested auto-height children that provably fit.
          {
            'id': 'fixed_col',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'justify-content': 'space-between',
              'height': '120px',
            },
            'children': [
              {
                'id': 'fc_top',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '6px'},
                'children': [
                  {
                    'id': 'fc_a',
                    'tag': 'span',
                    'style': {'display': 'block', 'height': '20px'},
                    'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(20, 33, 43)'},
                    'children': [
                      {'text': 'Top'},
                    ],
                  },
                ],
              },
              {
                'id': 'fc_bot',
                'tag': 'div',
                'style': {'display': 'block', 'height': '24px'},
                'text': {'font-size': '14px', 'line-height': '24px', 'color': 'rgb(20, 33, 43)'},
                'children': [
                  {'text': 'Bottom'},
                ],
              },
            ],
          },
          // 3) 8 exact-px rigid badges fitting inside 375px -> native Row!
          {
            'id': 'badge_row',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '4px'},
            'children': [
              for (var i = 1; i <= 8; i++)
                {
                  'id': 'b$i',
                  'tag': 'div',
                  'style': {
                    'display': 'block',
                    'width': '32px',
                    'height': '20px',
                    'flex-shrink': '0',
                    'background-color': 'rgb(226, 232, 240)',
                  },
                  'children': const [],
                },
            ],
          },
          // 4) Animated OuterShadow hover cards.
          {
            'id': 'shadow_row',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
            'children': [shadowCard(1, 'Lisbon'), shadowCard(2, 'Porto')],
          },
          // 5) Repeated folded <details>/<summary> FAQ accordion (1 open, 3 closed).
          {
            'id': 'faq_sec',
            'tag': 'section',
            'style': {'display': 'block'},
            'children': [
              faqItem(1, 'Question one?', 'Answer one visible initially.', open: true),
              faqItem(2, 'Question two?', 'Answer two hidden initially.', open: false),
              faqItem(3, 'Question three?', 'Answer three hidden initially.', open: false),
              faqItem(4, 'Question four?', 'Answer four hidden initially.', open: false),
            ],
          },
            ],
          },
        ],
      },
    }, id: 'wave16-lowering');

    final dir = Directory.systemTemp.createTempSync('h2f_wave16_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cssBox = '${Directory.current.parent.path}/third_party/css_box';
    writePackage(
      [page],
      dir.path,
      name: 'wave16_test',
      cssBox: cssBox,
      cssBoxPath: cssBox,
      options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
    );

    final screen = File('${dir.path}/lib/src/wave16_lowering.dart').readAsStringSync();
    final styles = File('${dir.path}/lib/src/wave16_lowering_styles.dart').readAsStringSync();

    // 1) Expanded native Row & Column lowering: zero FlexLine / FlexCell!
    expect(screen, isNot(contains('FlexLine(')));
    expect(screen, isNot(contains('FlexCell(')));
    // 2) Animated OuterShadow hover card lowered to StatefulWidget + AnimatedContainer!
    expect(screen, contains('class _Link extends StatefulWidget'));
    expect(screen, contains('AnimatedContainer('));
    expect(screen, contains('OuterShadow('));
    // 3) Self-contained <details>/<summary> disclosures lowered to pure Flutter StatefulWidgets, ZERO StateOwner/CssStates/*Id!
    expect(screen, contains('class _FaqItem extends StatefulWidget'));
    expect(screen, contains('late var _open = widget.open;'));
    expect(screen, contains('class _FaqSummary extends StatefulWidget'));
    expect(screen, isNot(contains('StateOwner(')));
    expect(screen, isNot(contains('StateToggle(')));
    expect(screen, isNot(contains('CssStates(')));
    expect(screen, isNot(contains("import 'css_states.dart'")));
    expect(styles, isNot(contains("import 'css_states.dart'")));
    expect(File('${dir.path}/lib/src/css_states.dart').existsSync(), isFalse);
    expect(RegExp(r'final String \w+Id;').hasMatch(screen), isFalse);

    File('${dir.path}/test/wave16_live_test.dart').writeAsStringSync('''
import 'dart:ui' show PointerDeviceKind;
import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave16_test/wave16_test.dart';

void main() {
  testWidgets('animated OuterShadow hover and local details disclosures work live with zero CssStates', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Wave16Lowering()),
    );
    await tester.pumpAndSettle();

    // Hover shadow card: OuterShadow transitions cleanly via AnimatedContainer!
    final lisbon = find.text('Lisbon');
    final cardBox = find.ancestor(of: lisbon, matching: find.byType(AnimatedContainer)).first;
    final restShadow = tester.widget<AnimatedContainer>(cardBox).decoration as OuterShadow;
    expect(restShadow.shadows.single.offset, const Offset(0, 2));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(lisbon));
    await tester.pumpAndSettle();
    final hoverShadow = tester.widget<AnimatedContainer>(cardBox).decoration as OuterShadow;
    expect(hoverShadow.shadows.single.offset, const Offset(0, 14));

    // FAQ item 1 starts open; FAQ item 2 starts closed (Offstage).
    expect(find.text('Answer one visible initially.'), findsOneWidget);
    expect(find.text('Answer two hidden initially.'), findsNothing);

    // Tap Question one -> Answer one closes!
    await tester.tap(find.text('Question one?'));
    await tester.pumpAndSettle();
    expect(find.text('Answer one visible initially.'), findsNothing);

    // Tap Question two -> Answer two opens independently!
    await tester.tap(find.text('Question two?'));
    await tester.pumpAndSettle();
    expect(find.text('Answer two hidden initially.'), findsOneWidget);
    expect(find.text('Answer one visible initially.'), findsNothing);
  });
}
''');

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: dir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
    final runTest = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
    expect(runTest.exitCode, 0, reason: '${runTest.stdout}\n${runTest.stderr}');
  });

  test(
    'Wave 19: HTML-aligned sibling structure, subtree DefaultTextStyle.merge cascade, localized hover/press on radio pills, hoisted noLigatures, and 120-col formatting',
    () {
      Map<String, Object?> heading(String id, String text, String emText, String color) => {
        'id': id,
        'tag': 'h2',
        'attrs': {'class': 'section-title'},
        'style': {'display': 'block', 'max-width': '480px', 'margin-bottom': '16px'},
        'text': {'font-size': '32px', 'letter-spacing': '-0.64px', 'color': color},
        'children': [
          {'text': text},
          {
            'id': '${id}_em',
            'tag': 'em',
            'style': {'display': 'inline'},
            'text': {'font-size': '32px', 'font-style': 'italic', 'letter-spacing': '-0.64px', 'color': 'rgb(210, 60, 27)'},
            'children': [
              {'text': emText},
            ],
          },
        ],
      };

      Map<String, Object?> pill(int n, String label) => {
        'id': 'pill$n',
        'tag': 'label',
        'attrs': {'class': 'pill', 'for': 'tab$n'},
        'style': {
          'display': 'flex',
          'cursor': 'pointer',
          'padding-top': '8px',
          'padding-right': '14px',
          'padding-bottom': '8px',
          'padding-left': '14px',
          'background-color': 'rgb(240, 240, 240)',
        },
        'states': {
          'pill$n:hover': {
            'style': {'background-color': 'rgb(225, 225, 225)'},
          },
          'tab$n:checked': {
            'style': {'background-color': 'rgb(20, 20, 20)'},
          },
        },
        'children': [
          {
            'id': 'pillTxt$n',
            'tag': 'span',
            'style': {'display': 'block'},
            'text': {'font-size': '14px', 'letter-spacing': '0.5px', 'color': 'rgb(22, 20, 15)'},
            'states': {
              'tab$n:checked': {
                'text': {'color': 'rgb(243, 239, 230)'},
              },
            },
            'children': [
              {'text': label},
            ],
          },
        ],
      };

      final page = Page.fromJson({
        'width': 1024,
        'height': 800,
        'stateIndex': {
          for (final n in [1, 2, 3]) ...{
            'pill$n:hover': ['pill$n'],
            'tab$n:checked': ['pill$n', 'pillTxt$n'],
          },
        },
        'root': {
          'id': 'e0',
          'tag': 'body',
          'style': {'display': 'flex', 'flex-direction': 'column', 'color': 'rgb(22, 20, 15)'},
          'children': [
            for (final n in [1, 2, 3])
              {
                'id': 'tab$n',
                'tag': 'input',
                'attrs': {'type': 'radio', 'name': 'filter', if (n == 1) 'checked': ''},
                'style': {
                  'display': 'block',
                  'position': 'absolute',
                  'width': '1px',
                  'height': '1px',
                  'overflow-x': 'hidden',
                  'overflow-y': 'hidden',
                  'clip': 'rect(0px, 0px, 0px, 0px)',
                },
              },
            {
              'id': 'filters',
              'tag': 'div',
              'attrs': {'class': 'filters'},
              'style': {'display': 'flex', 'column-gap': '8px'},
              'children': [pill(1, 'All'), pill(2, 'Brand'), pill(3, 'Digital')],
            },
            {
              'id': 'lightSec',
              'tag': 'section',
              'attrs': {'class': 'section-light'},
              'style': {'display': 'flex', 'flex-direction': 'column'},
              'children': [
                heading('hLight', 'Light ', 'heading', 'rgb(22, 20, 15)'),
                {
                  'id': 'pLight1',
                  'tag': 'p',
                  'style': {'display': 'block'},
                  'text': {'font-size': '16px', 'color': 'rgb(22, 20, 15)'},
                  'children': [
                    {'text': 'Body one'},
                  ],
                },
                {
                  'id': 'pLight2',
                  'tag': 'p',
                  'style': {'display': 'block'},
                  'text': {'font-size': '16px', 'color': 'rgb(22, 20, 15)'},
                  'children': [
                    {'text': 'Body two'},
                  ],
                },
              ],
            },
            {
              'id': 'darkSec',
              'tag': 'section',
              'attrs': {'class': 'section-dark'},
              'style': {
                'display': 'flex',
                'flex-direction': 'column',
                'background-color': 'rgb(22, 20, 15)',
                'color': 'rgb(243, 239, 230)',
              },
              'children': [
                heading('hDark', 'Dark ', 'heading', 'rgb(243, 239, 230)'),
                {
                  'id': 'pDark',
                  'tag': 'p',
                  'style': {'display': 'block'},
                  'text': {'font-size': '16px', 'color': 'rgb(243, 239, 230)'},
                  'children': [
                    {'text': 'Dark body'},
                  ],
                },
              ],
            },
          ],
        },
      }, id: 'wave19-structure');

      final dir = Directory.systemTemp.createTempSync('h2f_wave19_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cssBox = '${Directory.current.parent.path}/third_party/css_box';
      writePackage(
        [page],
        dir.path,
        name: 'wave19_test',
        cssBox: cssBox,
        cssBoxPath: cssBox,
        options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
      );

      final screen = File('${dir.path}/lib/src/wave19_structure.dart').readAsStringSync();
      final styles = File('${dir.path}/lib/src/wave19_structure_styles.dart').readAsStringSync();
      final optsYaml = File('${dir.path}/analysis_options.yaml').readAsStringSync();

      // 1. Direct HTML sibling calls (no invented for-loop), localized pill hover, zero .flag().
      expect(screen, isNot(contains('for (final ')));
      expect(screen, isNot(contains('.flag(')));
      expect(screen, contains('class _Pill extends StatefulWidget'));
      expect(screen, contains('var _hovered = false;'));

      // 2. Subtree DefaultTextStyle.merge cascades dark section color so _SectionTitle shares 1 style.
      expect(screen, contains('DefaultTextStyle.merge('));
      expect(screen, contains('class _SectionTitle extends StatelessWidget'));
      expect(screen, isNot(contains('styleAlt')));

      // 3. Repeated ligature suppression hoisted to a single `noLigatures` const in _styles.dart.
      expect(styles, contains("const noLigatures = [FontFeature('liga', 0), FontFeature('clig', 0), FontFeature('calt', 0)];"));
      expect(RegExp(r"FontFeature\('liga', 0\)").allMatches(styles).length, 1);
      expect(styles, contains('fontFeatures: noLigatures'));

      // 4. 120-column formatting configured in analysis_options.yaml.
      expect(optsYaml, contains('page_width: 120'));

      final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: dir.path);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
      final smoke = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
      expect(smoke.exitCode, 0, reason: '${smoke.stdout}\n${smoke.stderr}');
    },
  );

  test(
    'Wave 20/21: hoists StateScope.of, subsumes OR chains, factors dark state branches, collapses responsive+dark styles, and passes flutter analyze & test',
    () {
      Map<String, Object?> segBtn(int n, String label, {required bool isDefault}) => {
        'id': 'seg$n',
        'tag': 'label',
        'attrs': {'for': 'r$n', 'class': 'seg-opt'},
        'style': {
          'display': 'inline-flex',
          'padding-top': '7px',
          'padding-right': '14px',
          'padding-bottom': '7px',
          'padding-left': '14px',
          'background-color': 'rgba(0, 0, 0, 0)',
          'border-top-left-radius': '999px',
          'border-top-right-radius': '999px',
          'border-bottom-right-radius': '999px',
          'border-bottom-left-radius': '999px',
          'cursor': 'pointer',
        },
        'states': {
          if (isDefault) ...{
            'r2:checked': {'style': {'background-color': 'rgba(0, 0, 0, 0)'}},
            'r3:checked': {'style': {'background-color': 'rgba(0, 0, 0, 0)'}},
            'r4:checked': {'style': {'background-color': 'rgba(0, 0, 0, 0)'}},
          },
          'r$n:checked': {'style': {'background-color': 'rgb(255, 255, 255)'}},
          'scheme:dark r$n:checked': {'style': {'background-color': 'rgb(20, 22, 28)'}},
        },
        'children': [
          {
            'id': 'segTxt$n',
            'tag': 'span',
            'style': {'display': 'block'},
            'text': {'font-size': '13px', 'font-weight': '600', 'color': 'rgb(78, 85, 100)'},
            'states': {
              'scheme:dark': {'text': {'color': 'rgb(170, 176, 189)'}},
              'r$n:checked': {'text': {'color': 'rgb(19, 21, 27)'}},
              'scheme:dark r$n:checked': {'text': {'color': 'rgb(241, 242, 245)'}},
              'seg$n:hover': {'text': {'color': 'rgb(19, 21, 27)'}},
              'scheme:dark seg$n:hover': {'text': {'color': 'rgb(241, 242, 245)'}},
            },
            'children': [
              {'text': label},
            ],
          },
        ],
      };

      Map<String, Object?> makeTree(double heroFontSize, double heroLetterSpacing) => {
        'id': 'e0',
        'tag': 'body',
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '16px',
          'background-color': 'rgb(246, 247, 249)',
          'color': 'rgb(19, 21, 27)',
        },
        'states': {
          'scheme:dark': {
            'style': {'background-color': 'rgb(11, 12, 16)', 'color': 'rgb(241, 242, 245)'},
          },
        },
        'children': [
          for (final n in [1, 2, 3, 4])
            {
              'id': 'r$n',
              'tag': 'input',
              'attrs': {'type': 'radio', 'name': 'metric', if (n == 1) 'checked': ''},
              'style': {
                'display': 'block',
                'position': 'absolute',
                'width': '1px',
                'height': '1px',
                'overflow-x': 'hidden',
                'overflow-y': 'hidden',
                'clip': 'rect(0px, 0px, 0px, 0px)',
              },
            },
          {
            'id': 'hero',
            'tag': 'h1',
            'attrs': {'class': 'hero-title'},
            'style': {'display': 'block'},
            'text': {
              'font-family': 'sans-serif',
              'font-size': '${heroFontSize}px',
              'font-weight': '700',
              'letter-spacing': '${heroLetterSpacing}px',
              'color': 'rgb(19, 21, 27)',
            },
            'ranges': [
              {
                'min': 0,
                'max': 640,
                'text': {'font-size': '24px', 'letter-spacing': '-0.6px'},
              },
              {
                'min': 641,
                'max': 1024,
                'text': {'font-size': '32px', 'letter-spacing': '-0.9px'},
              },
              {
                'min': 1025,
                'text': {'font-size': '40px', 'letter-spacing': '-1.2px'},
              },
            ],
            'states': {
              'scheme:dark': {
                'text': {'color': 'rgb(241, 242, 245)'},
              },
            },
            'children': [
              {'text': 'Pulse Overview'},
            ],
          },
          {
            'id': 'segs',
            'tag': 'div',
            'attrs': {'class': 'segmented'},
            'style': {'display': 'flex', 'column-gap': '6px'},
            'children': [
              segBtn(1, 'Steps', isDefault: true),
              segBtn(2, 'Calories', isDefault: false),
              segBtn(3, 'Minutes', isDefault: false),
              segBtn(4, 'Distance', isDefault: false),
            ],
          },
          // Read the radio state twice in root build() to verify StateScope.of(context) hoisting.
          for (final panel in [1, 2])
            {
              'id': 'panel$panel',
              'tag': 'div',
              'attrs': {'class': 'panel'},
              'style': {'display': 'block', 'background-color': 'rgb(255, 255, 255)'},
              'states': {
                'scheme:dark': {'style': {'background-color': 'rgb(20, 22, 28)'}},
                'r2:checked': {'style': {'background-color': 'rgb(240, 242, 246)'}},
                'r3:checked': {'style': {'background-color': 'rgb(240, 242, 246)'}},
                'r4:checked': {'style': {'background-color': 'rgb(240, 242, 246)'}},
                'r1:not(:checked)': {'style': {'background-color': 'rgb(240, 242, 246)'}},
              },
              'children': [
                {
                  'id': 'ptxt$panel',
                  'tag': 'span',
                  'style': {'display': 'block'},
                  'text': {'font-size': '14px', 'color': 'rgb(19, 21, 27)'},
                  'states': {
                    'scheme:dark': {'text': {'color': 'rgb(241, 242, 245)'}},
                  },
                  'children': [
                    {'text': 'Panel $panel'},
                  ],
                },
              ],
            },
        ],
      };

      final stateIndex = <String, List<String>>{
        'scheme:dark': ['e0', 'hero', 'panel1', 'panel2', 'ptxt1', 'ptxt2', 'segTxt1', 'segTxt2', 'segTxt3', 'segTxt4'],
        for (final n in [1, 2, 3, 4]) ...{
          'r$n:checked': ['seg$n', 'segTxt$n', if (n >= 2) ...['panel1', 'panel2']],
          'scheme:dark r$n:checked': ['seg$n', 'segTxt$n'],
          'seg$n:hover': ['segTxt$n'],
          'scheme:dark seg$n:hover': ['segTxt$n'],
        },
        'r1:not(:checked)': ['panel1', 'panel2'],
      };

      final page = Page.fromJson({
        'viewport': {'width': 1280, 'height': 800},
        'tokens': {
          '--bg': 'rgb(246, 247, 249)',
          '--surface': 'rgb(255, 255, 255)',
          '--text': 'rgb(19, 21, 27)',
          '--text-2': 'rgb(78, 85, 100)',
        },
        'darkTokens': {
          '--bg': 'rgb(11, 12, 16)',
          '--surface': 'rgb(20, 22, 28)',
          '--text': 'rgb(241, 242, 245)',
          '--text-2': 'rgb(170, 176, 189)',
        },
        'stateIndex': stateIndex,
        'root': makeTree(40, -1.2),
      }, id: 'wave21-demo');

      final dir = Directory.systemTemp.createTempSync('h2f_wave21_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cssBox = '${Directory.current.parent.path}/third_party/css_box';
      writePackage(
        [page],
        dir.path,
        name: 'wave21_test',
        cssBox: cssBox,
        cssBoxPath: cssBox,
        options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
      );

      final screen = File('${dir.path}/lib/src/wave21_demo.dart').readAsStringSync();
      final styles = File('${dir.path}/lib/src/wave21_demo_styles.dart').readAsStringSync();

      // 1. Zero stringly-typed .flag() lookups anywhere.
      expect(screen, isNot(contains('.flag(')));

      // 2. StateScope.of(context) hoisted into `final state = ...StateScope.of(context);` in build().
      expect(screen, contains('final state = _Wave21DemoStateScope.of(context);'));

      // 3. Algebraic || subsumption collapses `== 1 || == 2 || == 3 || != 0` into `!= 0`.
      expect(screen, contains('!= 0'));
      expect(RegExp(r'== [123]\s*\|\|[^;\n]*!= 0').hasMatch(screen), isFalse);

      // 4. Paired light/dark state branches factor into single condition + themed style (no `context.isDark &&`).
      expect(screen, isNot(contains('context.isDark &&')));

      // 5. Responsive + dark hero heading collapses into ONE TextStyle using `.bp<double>(` + `Wave21DemoColors.of(context)`.
      expect(styles, contains('Wave21DemoColors.of(context)'));
      expect(styles, contains('.bp<double>('));
      expect(styles, isNot(contains('heroTitleTextAlt')));

      final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: dir.path);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
      final smoke = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
      expect(smoke.exitCode, 0, reason: '${smoke.stdout}\n${smoke.stderr}');
    },
  );

  test(
    'Waves 23-25: zero css_box centered shell with Container fusion, visible-node theme DefaultTextStyle, native slider/select fidelity, and passes flutter analyze & test',
    () {
      final page = Page.fromJson({
        'viewport': {'width': 768, 'height': 860},
        'tokens': {
          '--bg': 'rgb(241, 245, 249)',
          '--surface': 'rgb(255, 255, 255)',
          '--ink': 'rgb(15, 23, 42)',
          '--border': 'rgb(226, 232, 240)',
          '--accent': 'rgb(79, 70, 229)',
        },
        'darkTokens': {
          '--bg': 'rgb(11, 15, 23)',
          '--surface': 'rgb(19, 25, 38)',
          '--ink': 'rgb(241, 245, 249)',
          '--border': 'rgb(37, 48, 70)',
          '--accent': 'rgb(129, 140, 248)',
        },
        'stateIndex': {
          'scheme:dark': ['html0', 'body0', 'sheet', 'lbl1', 'lbl2', 'swTrack'],
          'sw0:checked': ['swTrack', 'swThumb'],
        },
        'root': {
          'id': 'html0',
          'tag': 'html',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'body0',
              'tag': 'body',
              'style': {
                'box-sizing': 'border-box',
                'display': 'flex',
                'justify-content': 'center',
                'min-height': '100vh',
                'padding-top': '40px',
                'padding-right': '20px',
                'padding-bottom': '40px',
                'padding-left': '20px',
                'background-color': 'rgb(241, 245, 249)',
                'color': 'rgb(15, 23, 42)',
              },
              'states': {
                'scheme:dark': {
                  'style': {'background-color': 'rgb(11, 15, 23)', 'color': 'rgb(241, 245, 249)'},
                },
              },
              'children': [
                {
                  'id': 'sheet',
                  'tag': 'main',
                  'attrs': {'class': 'sheet'},
                  'style': {
                    'box-sizing': 'border-box',
                    'display': 'flex',
                    'flex-direction': 'column',
                    'row-gap': '16px',
                    'width': '100%',
                    'max-width': '560px',
                    'align-self': 'flex-start',
                    'padding-top': '28px',
                    'padding-right': '28px',
                    'padding-bottom': '28px',
                    'padding-left': '28px',
                    'background-color': 'rgb(255, 255, 255)',
                    'border-top-left-radius': '22px',
                    'border-top-right-radius': '22px',
                    'border-bottom-right-radius': '22px',
                    'border-bottom-left-radius': '22px',
                  },
                  'states': {
                    'scheme:dark': {
                      'style': {'background-color': 'rgb(19, 25, 38)'},
                    },
                  },
                  'children': [
                    // Hidden sr-only checkbox with UA Arial text — must NOT win _pickTextBase!
                    {
                      'id': 'sw0',
                      'tag': 'input',
                      'attrs': {'id': 'sw0', 'type': 'checkbox', 'class': 'sr-only'},
                      'style': {
                        'display': 'block',
                        'position': 'absolute',
                        'width': '1px',
                        'height': '1px',
                        'overflow-x': 'hidden',
                        'overflow-y': 'hidden',
                        'clip': 'rect(0px, 0px, 0px, 0px)',
                      },
                      'text': {'font-family': 'Arial', 'font-size': '13.33px', 'color': 'rgb(0, 0, 0)'},
                    },
                    {
                      'id': 'lbl1',
                      'tag': 'span',
                      'style': {'display': 'block'},
                      'text': {'font-family': 'sans-serif', 'font-size': '14px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
                      'states': {
                        'scheme:dark': {'text': {'color': 'rgb(241, 245, 249)'}},
                      },
                      'children': [{'text': 'Display name'}],
                    },
                    {
                      'id': 'lbl2',
                      'tag': 'span',
                      'style': {'display': 'block'},
                      'text': {'font-family': 'sans-serif', 'font-size': '14px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
                      'states': {
                        'scheme:dark': {'text': {'color': 'rgb(241, 245, 249)'}},
                      },
                      'children': [{'text': 'Focus timer'}],
                    },
                    {
                      'id': 'rng0',
                      'tag': 'input',
                      'attrs': {'type': 'range', 'min': '15', 'max': '60', 'value': '25'},
                      'style': {
                        'display': 'block',
                        'width': '240px',
                        'height': '16px',
                        'accent-color': 'rgb(79, 70, 229)',
                      },
                      'control': {'kind': 'range', 'value': '25'},
                    },
                    {
                      'id': 'sel0',
                      'tag': 'select',
                      'style': {
                        'display': 'block',
                        'width': '240px',
                        'height': '38px',
                        'padding-left': '12px',
                        'padding-right': '12px',
                        'background-color': 'rgb(248, 250, 252)',
                      },
                      'text': {'font-family': 'sans-serif', 'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
                      'control': {
                        'kind': 'select',
                        'selectedLabel': 'Daily summary',
                        'options': [
                          {'label': 'Daily summary', 'selected': true},
                          {'label': 'Weekly digest', 'selected': false},
                        ],
                      },
                    },
                    {
                      'id': 'swTrack',
                      'tag': 'label',
                      'attrs': {'for': 'sw0', 'class': 'switch'},
                      'style': {
                        'display': 'block',
                        'position': 'relative',
                        'width': '46px',
                        'height': '26px',
                        'background-color': 'rgb(203, 213, 225)',
                        'border-top-left-radius': '999px',
                        'border-top-right-radius': '999px',
                        'border-bottom-right-radius': '999px',
                        'border-bottom-left-radius': '999px',
                        'cursor': 'pointer',
                      },
                      'states': {
                        'sw0:checked': {'style': {'background-color': 'rgb(79, 70, 229)'}},
                      },
                      'children': [
                        {
                          'id': 'swThumb',
                          'tag': 'span',
                          'style': {
                            'display': 'block',
                            'position': 'absolute',
                            'top': '3px',
                            'left': '3px',
                            'width': '20px',
                            'height': '20px',
                            'background-color': 'rgb(255, 255, 255)',
                            'border-top-left-radius': '999px',
                            'border-top-right-radius': '999px',
                            'border-bottom-right-radius': '999px',
                            'border-bottom-left-radius': '999px',
                          },
                          'states': {
                            'sw0:checked': {'style': {'transform': 'translateX(20px)'}},
                          },
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      }, id: 'wave25-shell');

      final dir = Directory.systemTemp.createTempSync('h2f_wave25_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cssBox = '${Directory.current.parent.path}/third_party/css_box';
      writePackage(
        [page],
        dir.path,
        name: 'wave25_test',
        cssBox: cssBox,
        cssBoxPath: cssBox,
        options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
      );

      final screen = File('${dir.path}/lib/src/wave25_shell.dart').readAsStringSync();
      final styles = File('${dir.path}/lib/src/wave25_shell_styles.dart').readAsStringSync();

      // 1. Zero css_box imports/widgets (pure Flutter SingleChildScrollView + fused Containers).
      expect(screen, isNot(contains('package:css_box/css_box.dart')));
      expect(screen, isNot(contains('FlexLine(')));
      expect(screen, isNot(contains('ScrollBox(')));
      expect(screen, contains('SingleChildScrollView('));

      // 2. Container fusion: outer minHeight+alignment+padding+color & inner maxWidth+width+padding+decoration.
      expect(screen, contains('BoxConstraints(minHeight: context.h)'));
      expect(screen, contains('alignment: .topCenter'));
      expect(screen, contains('BoxConstraints(maxWidth: 560)'));
      expect(screen, contains('width: double.infinity'));

      // 3. Native slider & select fidelity.
      expect(screen, contains('solidThumb: true'));
      expect(screen, contains('paintTrackAtRest: true'));
      expect(screen, contains('showChevron: true'));

      // 4. Visible-node DefaultTextStyle cascades light/dark ink color and drops empty TextStyle().
      expect(styles, contains('Wave25ShellColors.of(context).ink'));
      expect(styles, isNot(contains('Arial')));
      expect(screen, isNot(contains('style: TextStyle()')));

      final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: dir.path);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
      final smoke = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
      expect(smoke.exitCode, 0, reason: '${smoke.stdout}\n${smoke.stderr}');
    },
  );

  test(
    'Waves 26-29: min-height space-between Column, pill BoxShadow, deduped ListenableBuilder & MouseRegion, and Container fusion pass live Flutter tests',
    () {
      final bodyText = {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'};
      final page = Page.fromJson({
        'width': 420,
        'height': 844,
        'bands': [0],
        'stateIndex': {
          'c1:checked': ['lbl1', 'swatch1', 'badge1'],
          'c1:not(:checked)': ['lbl1', 'swatch1', 'badge1'],
          'lbl1:hover': ['lbl1'],
        },
        'openers': {'c1:checked': ['lbl1'], 'c1:not(:checked)': ['lbl1']},
        'closers': {'c1:checked': ['lbl1'], 'c1:not(:checked)': ['lbl1']},
        'root': {
          'id': 'e0',
          'tag': 'html',
          'style': {'display': 'block'},
          'text': bodyText,
          'children': [
            {
              'id': 'e1',
              'tag': 'body',
              'style': {'display': 'block', 'background-color': 'rgb(248, 250, 252)', 'padding-top': '16px', 'padding-bottom': '16px', 'padding-left': '16px', 'padding-right': '16px'},
              'text': bodyText,
              'children': [
                {
                  'id': 'c1',
                  'tag': 'input',
                  'attrs': {'type': 'checkbox', 'id': 'c1', 'checked': ''},
                  'control': {'kind': 'checkbox', 'checked': true},
                  'style': {
                    'display': 'block',
                    'position': 'absolute',
                    'width': '1px',
                    'height': '1px',
                    'overflow-x': 'hidden',
                    'overflow-y': 'hidden',
                    'clip': 'rect(0px, 0px, 0px, 0px)',
                  },
                  'children': const [],
                },
                // 1) Auto-height min-height: 320px space-between column (zero FlexLine).
                {
                  'id': 'stage',
                  'tag': 'div',
                  'style': {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'justify-content': 'space-between',
                    'min-height': '320px',
                    'padding-top': '16px',
                    'padding-bottom': '16px',
                    'padding-left': '16px',
                    'padding-right': '16px',
                    'background-color': 'rgb(255, 255, 255)',
                    'border-top-left-radius': '16px',
                    'border-top-right-radius': '16px',
                    'border-bottom-right-radius': '16px',
                    'border-bottom-left-radius': '16px',
                  },
                  'children': [
                    // 2) Rigid row with >20 char short text fitting within 350px -> Row.
                    {
                      'id': 'metaRow',
                      'tag': 'div',
                      'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px', 'align-items': 'center'},
                      'children': [
                        {
                          'id': 'dot',
                          'tag': 'div',
                          'style': {'display': 'block', 'width': '10px', 'height': '10px', 'flex-shrink': '0', 'background-color': 'rgb(79, 70, 229)', 'border-top-left-radius': '999px', 'border-top-right-radius': '999px', 'border-bottom-right-radius': '999px', 'border-bottom-left-radius': '999px'},
                          'children': const [],
                        },
                        {
                          'id': 'metaTxt',
                          'tag': 'div',
                          'style': {'display': 'block', 'flex-shrink': '0'},
                          'text': {'font-family': 'sans-serif', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(100, 116, 139)'},
                          'children': [{'text': 'Updated two minutes ago'}],
                        },
                      ],
                    },
                    // 3) Opaque full-pill swatch with concentric spread shadow -> native BoxDecoration(boxShadow:) without OuterShadow,
                    //    plus nested ListenableBuilder deduplication & merged MouseRegion.
                    {
                      'id': 'lbl1',
                      'tag': 'label',
                      'attrs': {'for': 'c1'},
                      'style': {
                        'display': 'flex',
                        'flex-direction': 'row',
                        'align-items': 'center',
                        'column-gap': '10px',
                        'cursor': 'pointer',
                        'padding-top': '8px',
                        'padding-bottom': '8px',
                        'padding-left': '12px',
                        'padding-right': '12px',
                        'background-color': 'rgb(238, 242, 255)',
                        'border-top-left-radius': '12px',
                        'border-top-right-radius': '12px',
                        'border-bottom-right-radius': '12px',
                        'border-bottom-left-radius': '12px',
                      },
                      'states': {
                        'c1:not(:checked)': {'style': {'background-color': 'rgb(241, 245, 249)'}},
                        'lbl1:hover': {'style': {'background-color': 'rgb(224, 231, 255)'}},
                      },
                      'children': [
                        {
                          'id': 'swatch1',
                          'tag': 'span',
                          'style': {
                            'display': 'block',
                            'width': '24px',
                            'height': '24px',
                            'flex-shrink': '0',
                            'background-color': 'rgb(24, 24, 27)',
                            'border-top-left-radius': '999px',
                            'border-top-right-radius': '999px',
                            'border-bottom-right-radius': '999px',
                            'border-bottom-left-radius': '999px',
                            'box-shadow': 'rgb(255, 255, 255) 0px 0px 0px 2px, rgb(24, 24, 27) 0px 0px 0px 4px',
                          },
                          'states': {
                            'c1:not(:checked)': {'style': {'box-shadow': 'none'}},
                          },
                          'children': const [],
                        },
                        {
                          'id': 'badge1',
                          'tag': 'span',
                          'style': {'display': 'block', 'flex-shrink': '0'},
                          'text': {'font-family': 'sans-serif', 'font-size': '13px', 'line-height': '18px', 'color': 'rgb(79, 70, 229)'},
                          'states': {
                            'c1:not(:checked)': {'text': {'font-family': 'sans-serif', 'font-size': '13px', 'line-height': '18px', 'color': 'rgb(100, 116, 139)'}},
                          },
                          'children': [{'text': 'Active ring'}],
                        },
                      ],
                    },
                    // 4) Link with cursor: pointer -> single HtmlLink with no redundant outer cursor-only MouseRegion.
                    {
                      'id': 'cta',
                      'tag': 'a',
                      'attrs': {'href': '#go'},
                      'style': {'display': 'block', 'cursor': 'pointer', 'padding-top': '10px', 'padding-bottom': '10px', 'background-color': 'rgb(79, 70, 229)', 'border-top-left-radius': '10px', 'border-top-right-radius': '10px', 'border-bottom-right-radius': '10px', 'border-bottom-left-radius': '10px'},
                      'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(255, 255, 255)', 'text-align': 'center'},
                      'children': [{'text': 'Continue'}],
                    },
                  ],
                },
              ],
            },
          ],
        },
      }, id: 'wave29-polish');

      final dir = Directory.systemTemp.createTempSync('h2f_wave29_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cssBox = '${Directory.current.parent.path}/third_party/css_box';
      writePackage(
        [page],
        dir.path,
        name: 'wave29_test',
        cssBox: cssBox,
        cssBoxPath: cssBox,
        options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
      );

      final screen = File('${dir.path}/lib/src/wave29_polish.dart').readAsStringSync();
      // Zero css_box widgets/import: min-height space-between Column, rigid Row, and full-pill concentric BoxShadow all lower natively!
      expect(screen, isNot(contains('package:css_box/css_box.dart')));
      expect(screen, isNot(contains('FlexLine(')));
      expect(screen, isNot(contains('OuterShadow(')));
      expect(screen, contains('mainAxisAlignment: .spaceBetween'));
      // Adjacent MouseRegion -> MouseRegion merged, and no redundant cursor-only MouseRegion over HtmlLink.
      expect(RegExp(r'MouseRegion\([^)]*child:\s*MouseRegion\(').hasMatch(screen), isFalse);
      expect(RegExp(r'MouseRegion\(\s*cursor:\s*SystemMouseCursors\.click,\s*opaque:\s*false,\s*child:\s*HtmlLink\(').hasMatch(screen), isFalse);

      final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: dir.path);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
      final smoke = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
      expect(smoke.exitCode, 0, reason: '${smoke.stdout}\n${smoke.stderr}');
    },
  );

  test(
    'Wave 37 layout & paint fidelity: grid overflow alignment, span+gap, single overflow grow, negative spread, strut, wide word',
    () {
      final page = Page.fromJson({
        'width': 390,
        'height': 844,
        'root': {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block', 'background-color': 'rgb(255, 255, 255)'},
          'children': [
            {
              'id': 'wrap',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
              'children': [
                // 1) Fixed-height single-row CSS Grid with align-items: end and child taller than inner roomH (76 > 61).
                {
                  'id': 'nav_grid',
                  'tag': 'nav',
                  'style': {
                    'box-sizing': 'border-box',
                    'display': 'grid',
                    'grid-template-columns': 'repeat(3, 1fr)',
                    'align-items': 'end',
                    'height': '84px',
                    'padding-bottom': '22px',
                    'border-top-width': '1px',
                    'border-top-style': 'solid',
                    'border-top-color': 'rgb(200, 200, 200)',
                  },
                  'children': [
                    {'id': 'nav_a', 'tag': 'div', 'style': {'display': 'block', 'height': '48px'}, 'children': const []},
                    {'id': 'nav_tall', 'tag': 'div', 'style': {'display': 'block', 'height': '76px'}, 'children': const []},
                    {'id': 'nav_c', 'tag': 'div', 'style': {'display': 'block', 'height': '48px'}, 'children': const []},
                  ],
                },
                // 2) Partial-row spanning CSS Grid item with column-gap > 0 keeps Tracks.
                {
                  'id': 'span_grid',
                  'tag': 'div',
                  'style': {
                    'display': 'grid',
                    'grid-template-columns': 'repeat(12, 1fr)',
                    'column-gap': '24px',
                  },
                  'children': [
                    {'id': 'sg_a', 'tag': 'div', 'style': {'display': 'block', 'grid-column-start': 'span 10', 'height': '20px'}, 'children': const []},
                    {'id': 'sg_b', 'tag': 'div', 'style': {'display': 'block', 'grid-column-start': 'span 2', 'height': '20px'}, 'children': const []},
                  ],
                },
                // 3) Single-child definite-height flex column with unshrinkable growing child overflows natively without FlexLine.
                {
                  'id': 'grow_shell',
                  'tag': 'div',
                  'style': {'display': 'flex', 'flex-direction': 'column', 'height': '120px'},
                  'children': [
                    {
                      'id': 'grow_body',
                      'tag': 'div',
                      'style': {
                        'display': 'flex',
                        'flex-direction': 'column',
                        'flex-grow': '1',
                        'flex-shrink': '0',
                        'flex-basis': 'auto',
                      },
                      'children': [
                        {'id': 'gb_1', 'tag': 'div', 'style': {'display': 'block', 'height': '100px'}, 'children': const []},
                        {'id': 'gb_2', 'tag': 'div', 'style': {'display': 'block', 'height': '100px'}, 'children': const []},
                      ],
                    },
                  ],
                },
                // 4) Negative spread shadow on rounded opaque box keeps OuterShadow.
                {
                  'id': 'neg_shadow',
                  'tag': 'div',
                  'style': {
                    'display': 'block',
                    'height': '48px',
                    'background-color': 'rgb(61, 90, 43)',
                    'border-top-left-radius': '24px',
                    'border-top-right-radius': '18px',
                    'border-bottom-right-radius': '22px',
                    'border-bottom-left-radius': '16px',
                    'box-shadow': 'rgba(40, 50, 20, 0.6) 0px 30px 44px -28px',
                  },
                  'children': const [],
                },
                // 5) Single-span block retains block CSS strut when span line-height < block line-height.
                {
                  'id': 'strut_p',
                  'tag': 'p',
                  'style': {'display': 'block'},
                  'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '24px', 'color': 'rgb(20, 20, 20)'},
                  'children': [
                    {
                      'id': 'strut_span',
                      'tag': 'span',
                      'style': {'display': 'inline'},
                      'text': {'font-family': 'sans-serif', 'font-size': '12px', 'line-height': '14px', 'color': 'rgb(80, 80, 80)'},
                      'children': [{'text': '01'}],
                    },
                  ],
                },
                // 6) Single wide word under overflow-wrap: normal never mid-word breaks.
                {
                  'id': 'wide_word',
                  'tag': 'div',
                  'style': {'display': 'block', 'width': '110px'},
                  'text': {'font-family': 'sans-serif', 'font-size': '28px', 'line-height': '32px', 'color': 'rgb(20, 20, 20)'},
                  'children': [{'text': 'Wednesday'}],
                },
                // 7) Percent-height child inside fixed-height block inside flex column resolves to SizedBox(height: 80).
                {
                  'id': 'pct_host',
                  'tag': 'div',
                  'style': {'display': 'block', 'height': '80px'},
                  'children': [
                    {
                      'id': 'pct_inner',
                      'tag': 'div',
                      'style': {'display': 'block', 'height': '100%', 'position': 'relative'},
                      'children': [
                        {'id': 'pct_abs', 'tag': 'div', 'style': {'display': 'block', 'position': 'absolute', 'top': '0px', 'left': '0px', 'width': '10px', 'height': '10px'}, 'children': const []},
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      }, id: 'wave37-fidelity');

      final dir = Directory.systemTemp.createTempSync('h2f_wave37_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cssBox = '${Directory.current.parent.path}/third_party/css_box';
      writePackage(
        [page],
        dir.path,
        name: 'wave37_test',
        cssBox: cssBox,
        cssBoxPath: cssBox,
        options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true),
      );

      final screen = File('${dir.path}/lib/src/wave37_fidelity.dart').readAsStringSync();
      final styles = File('${dir.path}/lib/src/wave37_fidelity_styles.dart').readAsStringSync();
      // 1) Fixed-height single-row grid uses topLeft OverflowBox with minHeight: 61.
      expect(screen, contains('minHeight: 61'));
      expect(screen, contains('alignment: .topLeft'));
      // 2) Partial-row span + column-gap keeps Tracks.
      expect(screen, contains('Tracks('));
      // 3) Single-child unshrinkable growing column lowers to OverflowBox without FlexLine.
      expect(screen, isNot(contains('FlexLine(')));
      // 4) Negative spread shadow on rounded opaque box keeps OuterShadow.
      expect(styles, contains('OuterShadow('));
      // 5) Single-span block keeps StrutStyle for block line-height 24.
      expect(screen, contains('StrutStyle('));
      // 6) Single wide word emits softWrap: false + TextOverflow.visible.
      expect(screen, contains('softWrap: false'));
      expect(screen, contains('overflow: .visible'));
      // 7) Percent-height child inside 80px block emits SizedBox(height: 80) rather than heightFactor.
      expect(screen, isNot(contains('heightFactor:')));

      final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: dir.path);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
      final smoke = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
      expect(smoke.exitCode, 0, reason: '${smoke.stdout}\n${smoke.stderr}');
    },
  );

  test(
    'Wave 38 modular file splitting (--split-sections) and clean app-scaffold mode (--no-web-links)',
    () {
      Map<String, dynamic> featureCard(String id, String title, String desc, String href) => {
        'id': id,
        'tag': 'article',
        'attrs': {'class': 'feature-card'},
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'padding-top': '16px',
          'padding-right': '16px',
          'padding-bottom': '16px',
          'padding-left': '16px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-left-radius': '12px',
          'border-top-right-radius': '12px',
          'border-bottom-right-radius': '12px',
          'border-bottom-left-radius': '12px',
          'border-top-width': '1px',
          'border-right-width': '1px',
          'border-bottom-width': '1px',
          'border-left-width': '1px',
          'border-top-style': 'solid',
          'border-right-style': 'solid',
          'border-bottom-style': 'solid',
          'border-left-style': 'solid',
          'border-top-color': 'rgb(226, 232, 240)',
          'border-right-color': 'rgb(226, 232, 240)',
          'border-bottom-color': 'rgb(226, 232, 240)',
          'border-left-color': 'rgb(226, 232, 240)',
        },
        'children': [
          {
            'id': '${id}_h',
            'tag': 'h3',
            'style': {'display': 'block'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'font-weight': '600', 'line-height': '22px', 'color': 'rgb(15, 23, 42)'},
            'children': [{'text': title}],
          },
          {
            'id': '${id}_p',
            'tag': 'p',
            'style': {'display': 'block'},
            'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(71, 85, 105)'},
            'children': [{'text': desc}],
          },
          {
            'id': '${id}_a',
            'tag': 'a',
            'attrs': {'href': href},
            'style': {'display': 'inline-block', 'cursor': 'pointer'},
            'text': {'font-family': 'sans-serif', 'font-size': '13px', 'font-weight': '600', 'line-height': '18px', 'color': 'rgb(37, 99, 235)'},
            'children': [{'text': 'Learn more'}],
          },
        ],
      };

      Map<String, dynamic> navItem(String id, String label, String href) => {
        'id': id,
        'tag': 'a',
        'attrs': {'href': href, 'class': 'nav-link'},
        'style': {
          'display': 'inline-block',
          'cursor': 'pointer',
          'padding-top': '6px',
          'padding-right': '6px',
          'padding-bottom': '6px',
          'padding-left': '6px',
          'border-top-left-radius': '6px',
          'border-top-right-radius': '6px',
          'border-bottom-right-radius': '6px',
          'border-bottom-left-radius': '6px',
          'background-color': 'rgba(0, 0, 0, 0)',
        },
        'states': {
          '$id:hover': {'style': {'background-color': 'rgb(241, 245, 249)'}},
        },
        'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
        'children': [{'text': label}],
      };

      final page = Page.fromJson({
        'width': 390,
        'height': 844,
        'stateIndex': {
          'n1:hover': ['n1'],
          'n2:hover': ['n2'],
          'n3:hover': ['n3'],
        },
        'root': {
          'id': 'body',
          'tag': 'body',
          'style': {'display': 'block', 'background-color': 'rgb(248, 250, 252)'},
          'children': [
            {
              'id': 'header',
              'tag': 'header',
              'attrs': {'class': 'site-header'},
              'style': {
                'display': 'flex',
                'flex-direction': 'row',
                'justify-content': 'space-between',
                'align-items': 'center',
                'padding-top': '14px',
                'padding-right': '16px',
                'padding-bottom': '14px',
                'padding-left': '16px',
                'background-color': 'rgb(255, 255, 255)',
              },
              'children': [
                navItem('n1', 'Home', '/'),
                navItem('n2', 'Pricing', '/pricing'),
                navItem('n3', 'Docs', '#docs'),
              ],
            },
            {
              'id': 'docs_section',
              'tag': 'section',
              'attrs': {'id': 'docs', 'class': 'features-section'},
              'style': {
                'display': 'flex',
                'flex-direction': 'column',
                'row-gap': '12px',
                'padding-top': '16px',
                'padding-right': '16px',
                'padding-bottom': '16px',
                'padding-left': '16px',
              },
              'children': [
                featureCard('c1', 'Fast Builds', 'Sub-second layout conversion.', '/builds'),
                featureCard('c2', 'Native Widgets', 'Standard Flutter primitives.', '/widgets'),
                featureCard('c3', 'Clean Styles', 'Consolidated theme tokens.', '/styles'),
                // Form controls in app-scaffold mode emit standalone form_controls.dart.
                {
                  'id': 'plan_select',
                  'tag': 'select',
                  'control': {
                    'selectedLabel': 'Free',
                    'options': [
                      {'label': 'Free', 'value': 'free', 'selected': true},
                      {'label': 'Pro Plan', 'value': 'pro'},
                    ],
                  },
                  'style': {
                    'display': 'block',
                    'padding-top': '8px',
                    'padding-right': '12px',
                    'padding-bottom': '8px',
                    'padding-left': '12px',
                    'background-color': 'rgb(255, 255, 255)',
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
                  },
                  'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
                  'children': const [],
                },
              ],
            },
            {
              'id': 'footer',
              'tag': 'footer',
              'attrs': {'class': 'site-footer'},
              'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px', 'padding-top': '16px', 'padding-right': '16px', 'padding-bottom': '16px', 'padding-left': '16px'},
              'children': [
                {'id': 'f1', 'tag': 'span', 'style': {'display': 'block'}, 'text': {'font-family': 'sans-serif', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(100, 116, 139)'}, 'children': [{'text': 'Acme Inc'}]},
                {'id': 'f2', 'tag': 'a', 'attrs': {'href': '#'}, 'style': {'display': 'block'}, 'text': {'font-family': 'sans-serif', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(100, 116, 139)'}, 'children': [{'text': 'Privacy'}]},
              ],
            },
          ],
        },
      }, id: 'landing');

      final dir = Directory.systemTemp.createTempSync('h2f_wave38_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cssBox = '${Directory.current.parent.path}/third_party/css_box';
      writePackage(
        [page],
        dir.path,
        name: 'wave38_app',
        cssBox: cssBox,
        cssBoxPath: cssBox,
        options: const Options(
          plain: true,
          sourceShapeOnly: true,
          states: true,
          splitStyles: true,
          splitSections: true,
          webLinks: false,
        ),
      );

      // 1) Clean app-scaffold mode: NO html_request.dart, NO HtmlRequestScope/HtmlLink/HtmlAnchorTarget!
      expect(File('${dir.path}/lib/src/html_request.dart').existsSync(), isFalse);
      expect(File('${dir.path}/lib/src/navigation.dart').existsSync(), isTrue);
      expect(File('${dir.path}/lib/src/form_controls.dart').existsSync(), isTrue);

      // 2) Modular split layout under lib/src/landing/.
      final landingDir = Directory('${dir.path}/lib/src/landing');
      expect(landingDir.existsSync(), isTrue);
      final mainFile = File('${landingDir.path}/landing.dart');
      expect(mainFile.existsSync(), isTrue);
      expect(File('${landingDir.path}/landing_styles.dart').existsSync(), isTrue);
      final partDartFiles = landingDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('/landing.dart') && !f.path.endsWith('_styles.dart'))
          .toList();
      expect(partDartFiles, isNotEmpty);

      final allLibCode = Directory('${dir.path}/lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      expect(allLibCode, isNot(contains('HtmlRequestScope')));
      expect(allLibCode, isNot(contains('HtmlLink(')));
      expect(allLibCode, isNot(contains('HtmlAnchorTarget')));
      expect(mainFile.readAsStringSync(), contains('final RouteHandler? onNavigate;'));
      expect(mainFile.readAsStringSync(), contains('RouteScope('));
      expect(allLibCode, contains('RouteScope.go(context, '));
      expect(allLibCode, contains("'/pricing'"));

      // 3) Live Flutter test: verify onNavigate fires '/pricing' and Overlay-backed HtmlSelect switches option.
      File('${dir.path}/test/nav_and_select_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave38_app/wave38_app.dart';

void main() {
  testWidgets('onNavigate and Overlay HtmlSelect work without HtmlRequestScope', (tester) async {
    final routes = <String>[];
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        builder: (context, _) => Landing(onNavigate: routes.add),
      ),
    );
    await tester.tap(find.text('Pricing'));
    await tester.pump();
    expect(routes, ['/pricing']);

    await tester.tap(find.text('Free'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pro Plan').last);
    await tester.pumpAndSettle();
    expect(find.text('Free'), findsNothing);
    expect(find.text('Pro Plan'), findsNWidgets(2)); // hidden longest-option sizer + selected label
  });
}
''');

      final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: dir.path);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
      final smoke = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
      expect(smoke.exitCode, 0, reason: '${smoke.stdout}\n${smoke.stderr}');
    },
  );

  test(
    'Wave 39 multi-page sharing: AppTokens/AppColors, shared_styles.dart, components.dart, and live multi-page routing',
    () {
      const logoSvg = '<svg width="24" height="24" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10" fill="#2563EB"/></svg>';

      Map<String, dynamic> navLink(String id, String label, String href) => {
        'id': id,
        'tag': 'a',
        'attrs': {'href': href, 'class': 'nav-link'},
        'style': {
          'display': 'inline-block',
          'cursor': 'pointer',
          'padding-top': '6px',
          'padding-right': '6px',
          'padding-bottom': '6px',
          'padding-left': '6px',
          'border-top-left-radius': '6px',
          'border-top-right-radius': '6px',
          'border-bottom-right-radius': '6px',
          'border-bottom-left-radius': '6px',
          'background-color': 'rgba(0, 0, 0, 0)',
        },
        'states': {
          '$id:hover': {'style': {'background-color': 'rgb(226, 232, 240)'}},
        },
        'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
        'children': [{'text': label}],
      };

      Map<String, dynamic> card(String id, String title, String subtitle, String accentCss) => {
        'id': id,
        'tag': 'article',
        'attrs': {'class': 'info-card'},
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '6px',
          'padding-top': '16px',
          'padding-right': '16px',
          'padding-bottom': '16px',
          'padding-left': '16px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-left-radius': '12px',
          'border-top-right-radius': '12px',
          'border-bottom-right-radius': '12px',
          'border-bottom-left-radius': '12px',
          'border-top-width': '2px',
          'border-top-style': 'solid',
          'border-top-color': accentCss,
        },
        'children': [
          {
            'id': '${id}_t',
            'tag': 'h3',
            'style': {'display': 'block'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'font-weight': '600', 'line-height': '22px', 'color': 'rgb(15, 23, 42)'},
            'children': [{'text': title}],
          },
          {
            'id': '${id}_s',
            'tag': 'p',
            'style': {'display': 'block'},
            'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(71, 85, 105)'},
            'children': [{'text': subtitle}],
          },
        ],
      };

      Page makePage(String id, String heading, List<Map<String, dynamic>> bodyKids, {String accent = '#2563eb', String accentRgb = 'rgb(37, 99, 235)'}) {
        return Page.fromJson({
          'width': 390,
          'height': 844,
          'tokens': {
            '--bg': '#f8fafc',
            '--ink': '#0f172a',
            '--accent': accent,
          },
          'darkTokens': {
            '--bg': '#0f172a',
            '--ink': '#f8fafc',
          },
          'stateIndex': {
            'scheme:dark': ['root', 'heading'],
            'n1:hover': ['n1'],
            'n2:hover': ['n2'],
            'n3:hover': ['n3'],
            'cta:hover': ['cta'],
          },
          'root': {
            'id': 'root',
            'tag': 'body',
            'style': {'display': 'block', 'background-color': 'rgb(248, 250, 252)'},
            'states': {
              'scheme:dark': {'style': {'background-color': 'rgb(15, 23, 42)'}},
            },
            'children': [
              {
                'id': 'hdr',
                'tag': 'header',
                'attrs': {'class': 'site-header'},
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'align-items': 'center',
                  'justify-content': 'space-between',
                  'padding-top': '12px',
                  'padding-right': '16px',
                  'padding-bottom': '12px',
                  'padding-left': '16px',
                  'background-color': 'rgb(255, 255, 255)',
                },
                'children': [
                  {'id': 'logo', 'tag': 'svg', 'svg': logoSvg, 'style': {'display': 'block', 'width': '24px', 'height': '24px'}, 'children': const []},
                  {
                    'id': 'nav',
                    'tag': 'nav',
                    'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '6px'},
                    'children': [
                      navLink('n1', 'Home', '/'),
                      navLink('n2', 'Pricing', '/pricing'),
                      navLink('n3', 'Settings', '/settings'),
                    ],
                  },
                ],
              },
              {
                'id': 'main',
                'tag': 'main',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'row-gap': '12px',
                  'padding-top': '16px',
                  'padding-right': '16px',
                  'padding-bottom': '16px',
                  'padding-left': '16px',
                },
                'children': [
                  {
                    'id': 'heading',
                    'tag': 'h1',
                    'style': {'display': 'block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '24px', 'font-weight': '700', 'line-height': '30px', 'color': 'rgb(15, 23, 42)'},
                    'states': {
                      'scheme:dark': {'text': {'color': 'rgb(248, 250, 252)'}},
                    },
                    'children': [{'text': heading}],
                  },
                  ...bodyKids,
                  {
                    'id': 'accent_bar',
                    'tag': 'div',
                    'style': {'display': 'block', 'height': '4px', 'background-color': accentRgb},
                    'children': const [],
                  },
                  {
                    'id': 'cta',
                    'tag': 'button',
                    'style': {
                      'display': 'inline-block',
                      'cursor': 'pointer',
                      'padding-top': '8px',
                      'padding-right': '14px',
                      'padding-bottom': '8px',
                      'padding-left': '14px',
                      'background-color': 'rgb(37, 99, 235)',
                    },
                    'states': {
                      'cta:hover': {'style': {'background-color': 'rgb(29, 78, 216)'}},
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(255, 255, 255)'},
                    'children': [{'text': 'Continue'}],
                  },
                ],
              },
            ],
          },
        }, id: id);
      }

      final pages = [
        makePage('home', 'Welcome Home', [
          card('h1', 'Fast Setup', 'Convert HTML to Flutter cleanly.', 'rgb(37, 99, 235)'),
          card('h2', 'Shared Theme', 'One design system across screens.', 'rgb(37, 99, 235)'),
        ]),
        makePage('pricing', 'Simple Pricing', [
          card('p1', 'Starter', 'Free for personal projects.', 'rgb(37, 99, 235)'),
          card('p2', 'Team', 'Built for growing teams.', 'rgb(37, 99, 235)'),
        ]),
        makePage(
          'settings',
          'Workspace Settings',
          [
            card('s1', 'Danger Zone', 'Uses page-local red accent.', 'rgb(220, 38, 38)'),
            card('s2', 'Billing', 'Manage subscription status.', 'rgb(220, 38, 38)'),
          ],
          accent: '#dc2626',
          accentRgb: 'rgb(220, 38, 38)',
        ),
      ];

      final dir = Directory.systemTemp.createTempSync('h2f_wave39_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final cssBox = '${Directory.current.parent.path}/third_party/css_box';
      writePackage(
        pages,
        dir.path,
        name: 'wave39_multi',
        cssBox: cssBox,
        cssBoxPath: cssBox,
        options: const Options(
          plain: true,
          sourceShapeOnly: true,
          states: true,
          splitStyles: true,
          splitSections: true,
          webLinks: false,
        ),
      );

      final tokensSrc = File('${dir.path}/lib/src/tokens.dart').readAsStringSync();
      final sharedStylesFile = File('${dir.path}/lib/src/shared_styles.dart');
      final componentsFile = File('${dir.path}/lib/src/components.dart');

      // 1) Shared theme tokens (`AppTokens` + `AppColors`) in tokens.dart; local override stays in settings_styles.dart.
      expect(tokensSrc, contains('abstract final class AppTokens'));
      expect(tokensSrc, contains('final class AppColors'));
      expect(tokensSrc, contains('0xFF2563EB'));
      final settingsStyles = Directory('${dir.path}/lib/src')
          .listSync(recursive: true)
          .whereType<File>()
          .firstWhere((f) => f.path.endsWith('settings_styles.dart'))
          .readAsStringSync();
      expect(settingsStyles, contains('0xFFDC2626'));

      // 2) Deduplicated shared styles & SVG logo in shared_styles.dart (zero SVG duplication in screen styles!).
      expect(sharedStylesFile.existsSync(), isTrue);
      final sharedStylesSrc = sharedStylesFile.readAsStringSync();
      expect(sharedStylesSrc, contains('<svg width="24"'));
      expect(settingsStyles, isNot(contains('<svg width="24"')));

      // 3) Promoted NavLink & InfoCard shared components in components.dart (zero duplication across screens).
      expect(componentsFile.existsSync(), isTrue);
      final componentsSrc = componentsFile.readAsStringSync();
      expect(componentsSrc, contains('class NavLink extends StatefulWidget'));
      expect(componentsSrc, contains('class InfoCard extends StatelessWidget'));

      // 4) Zero HtmlRequestScope / html_request.dart in app-scaffold mode.
      expect(File('${dir.path}/lib/src/html_request.dart').existsSync(), isFalse);
      final allLibCode = Directory('${dir.path}/lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      expect(allLibCode, isNot(contains('class _NavLink ')));
      expect(allLibCode, isNot(contains('HtmlRequestScope')));
      expect(allLibCode, isNot(contains('HtmlLink(')));

      // 5) Wired live multi-page preview router in example/lib/main.dart.
      final previewSrc = File('${dir.path}/example/lib/main.dart').readAsStringSync();
      expect(previewSrc, contains("'/pricing': 1"));
      expect(previewSrc, contains("'/settings': 2"));
      expect(previewSrc, contains('onNavigate: _navigate'));

      // 6) Live Flutter test driving cross-page navigation via generated onNavigate + shared NavLink.
      File('${dir.path}/test/multi_page_nav_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave39_multi/wave39_multi.dart';

class _TestApp extends StatefulWidget {
  const _TestApp();

  @override
  State<_TestApp> createState() => _TestAppState();
}

class _TestAppState extends State<_TestApp> {
  String _route = '/';

  void _go(String next) => setState(() => _route = next);

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      color: const Color(0xFFFFFFFF),
      builder: (context, _) => switch (_route) {
        '/pricing' => Pricing(onNavigate: _go),
        '/settings' => Settings(onNavigate: _go),
        _ => Home(onNavigate: _go),
      },
    );
  }
}

void main() {
  testWidgets('shared NavLink navigates live across Home, Pricing, and Settings', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const _TestApp());
    expect(find.text('Welcome Home'), findsOneWidget);

    await tester.tap(find.text('Pricing'));
    await tester.pumpAndSettle();
    expect(find.text('Simple Pricing'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Workspace Settings'), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome Home'), findsOneWidget);
  });
}
''');

      final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: dir.path);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
      final pubEx = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: '${dir.path}/example');
      expect(pubEx.exitCode, 0, reason: '${pubEx.stdout}\n${pubEx.stderr}');
      final analyzeEx = Process.runSync(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: '${dir.path}/example');
      expect(analyzeEx.exitCode, 0, reason: '${analyzeEx.stdout}\n${analyzeEx.stderr}');
      final smoke = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
      expect(smoke.exitCode, 0, reason: '${smoke.stdout}\n${smoke.stderr}');
    },
  );
}
