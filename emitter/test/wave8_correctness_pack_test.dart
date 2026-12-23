/// Regression tests for Wave 8 PR #56 (High-Impact Correctness Pack):
/// - Fix 1: a bordered `DecoratedBox` that animates keeps its border once
///   (`AnimatedContainer` pads its child by the border, `DecoratedBox` does not).
/// - Fix 2: a fluid SVG drawn past its `viewBox` answers its height in a dry
///   layout, which a bare `LayoutBuilder` does not.
/// - Fix 3: a rail that is `position: sticky` over some widths only leaves one
///   root scroller and one copy of the page, each width with its own layout.
/// - Fix 4: a `position: fixed` backdrop paints under the positioned flow that
///   follows it and over the backgrounds it stands in.
/// - Fix 5: `position: sticky; bottom: 0` in a body that is a scroll container
///   of its own (`overflow-x: hidden` on `html` and `body`) stays in the flow.
/// - Fix 6: a `<textarea>` cuts the lines past its rows.
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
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

Map<String, Object?> _el(
  String tag, {
  required String id,
  Map<String, String> attrs = const {},
  Map<String, String> style = const {'display': 'block'},
  Map<String, String>? text,
  Map<String, Object?>? states,
  List<Map<String, Object?>>? ranges,
  String? svg,
  Map<String, Object?>? control,
  List<Object> kids = const [],
}) => {
  'id': id,
  'tag': tag,
  'attrs': attrs,
  'style': style,
  'text': ?text,
  'states': ?states,
  'ranges': ?ranges,
  'svg': ?svg,
  'control': ?control,
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

Page _page(String id, Map<String, Object?> root, {int width = 390, int height = 600}) {
  final index = <String, Set<String>>{};
  void scan(Object? node) {
    if (node is! Map) return;
    for (final k in (node['states'] as Map? ?? const {}).keys) {
      (index[k as String] ??= {}).add(node['id'] as String);
    }
    (node['children'] as List? ?? const []).forEach(scan);
  }

  scan(root);
  return Page.fromJson(
    {
      'viewport': {'width': width, 'height': height},
      'fonts': const <Object>[],
      if (index.isNotEmpty)
        'stateIndex': {
          for (final e in index.entries) e.key: [...e.value],
        },
      'root': root,
    },
    id: id,
    resources: const PageResources(fonts: []),
  );
}

Map<String, Object?> _html({
  required List<Object> kids,
  Map<String, String> html = const {},
  Map<String, String> body = const {},
}) => _el(
  'html',
  id: 'html',
  style: {'display': 'block', ...html},
  kids: [
    _el('body', id: 'body', style: {'display': 'block', ...body}, kids: kids),
  ],
);

Map<String, String> _border(String width, {String color = 'rgb(15, 23, 42)'}) => {
  for (final s in const ['top', 'right', 'bottom', 'left']) ...{
    'border-$s-width': width,
    'border-$s-style': 'solid',
    'border-$s-color': color,
  },
};

Map<String, String> _padding(String v) => {
  for (final s in const ['top', 'right', 'bottom', 'left']) 'padding-$s': v,
};

String _emit(Page page, {Options options = _options}) => (Emitter(page, Tokens(), options: options)..lower()).render();

const _ease = {'transition-property': 'all', 'transition-duration': '0.15s', 'transition-timing-function': 'ease'};

/// Four hovered boxes 200 wide: a border of one width, a border that widens and
/// no border, each round 40 of content, and a border round one line of text.
Page _bordersPage() => _page(
  'w8_borders',
  _html(
    kids: [
      for (final (id, width, hover) in const [
        ('even', '2px', {'background-color': 'rgb(241, 245, 249)'}),
        (
          'widens',
          '2px',
          {
            'border-top-width': '6px',
            'border-right-width': '6px',
            'border-bottom-width': '6px',
            'border-left-width': '6px',
          },
        ),
        ('bare', '', {'background-color': 'rgb(241, 245, 249)'}),
        ('chip', '2px', {'background-color': 'rgb(241, 245, 249)'}),
      ])
        _el(
          'div',
          id: id,
          style: {
            'display': 'block',
            'width': '200px',
            'box-sizing': 'border-box',
            'background-color': 'rgb(255, 255, 255)',
            ..._padding('16px'),
            if (width.isNotEmpty) ..._border(width),
            ..._ease,
          },
          states: {
            '$id:hover': {'style': hover},
          },
          text: const {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
          kids: [
            if (id == 'chip')
              'Chip'
            else
              _el(
                'div',
                id: '${id}_in',
                style: const {'display': 'block', 'height': '40px', 'background-color': 'rgb(220, 38, 38)'},
              ),
          ],
        ),
    ],
  ),
);

/// A map 160 tall and as wide as its card, with a ring drawn past its viewBox,
/// between two lines of a flex column.
Page _svgPage() => _page(
  'w8_svg',
  _html(
    kids: [
      _el(
        'div',
        id: 'card',
        style: {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px', ..._padding('12px')},
        kids: [
          _el(
            'div',
            id: 'top',
            style: const {'display': 'block', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
          ),
          _el(
            'div',
            id: 'grid',
            style: const {
              'display': 'grid',
              'grid-template-columns': 'repeat(12, minmax(0px, 1fr))',
              'column-gap': '8px',
              'align-items': 'stretch',
            },
            kids: [
              _el(
                'div',
                id: 'plate',
                style: const {'display': 'block', 'grid-column-start': 'span 7', 'grid-column-end': 'span 7'},
                kids: [
                  _el(
                    'svg',
                    id: 'map',
                    attrs: const {'viewBox': '0 0 320 160'},
                    style: const {
                      'display': 'block',
                      'width': '100%',
                      'height': '160px',
                      'overflow-x': 'visible',
                      'overflow-y': 'visible',
                    },
                    svg:
                        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 160">'
                        '<circle cx="300" cy="150" r="60" fill="none" stroke="#ff5a65" stroke-width="2"/>'
                        '<rect x="0" y="0" width="320" height="160" fill="#0f172a"/></svg>',
                  ),
                ],
              ),
              _el(
                'div',
                id: 'side',
                style: const {
                  'display': 'block',
                  'grid-column-start': 'span 5',
                  'grid-column-end': 'span 5',
                  'background-color': 'rgb(4, 5, 6)',
                },
              ),
            ],
          ),
          _el(
            'div',
            id: 'foot',
            style: const {'display': 'block', 'height': '20px', 'background-color': 'rgb(7, 8, 9)'},
          ),
        ],
      ),
    ],
  ),
);

/// Two radios, and the panels one or the other shows: a state of the page.
List<Map<String, Object?>> _radios() => [
  for (final id in const ['pick_a', 'pick_b'])
    _el(
      'input',
      id: id,
      attrs: {'type': 'radio', 'name': 'pick', 'id': id, if (id == 'pick_a') 'checked': ''},
      style: const {'display': 'block', 'position': 'absolute', 'width': '1px', 'height': '1px', 'opacity': '0'},
      control: {'kind': 'radio', 'checked': id == 'pick_a', 'disabled': false},
    ),
];

List<Map<String, Object?>> _panels() => [
  for (final (id, name) in const [('pick_a', 'First'), ('pick_b', 'Second')])
    _el(
      'label',
      id: 'to_$name',
      attrs: {'for': id},
      style: const {'display': 'block', 'height': '24px'},
      text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
      kids: ['Show $name'],
    ),
  _el(
    'section',
    id: 'panel_a',
    style: const {'display': 'block', 'height': '30px'},
    states: const {
      'pick_a:not(:checked)': {
        'style': {'display': 'none'},
      },
    },
    text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
    kids: ['First panel'],
  ),
  _el(
    'section',
    id: 'panel_b',
    style: const {'display': 'none', 'height': '30px'},
    states: const {
      'pick_b:checked': {
        'style': {'display': 'block'},
      },
    },
    text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
    kids: ['Second panel'],
  ),
];

/// A page whose rail is a sticky column over 1024px, or where a radio shows it, and a dock fixed to the
/// foot of the window under it, where the main column's cards stand in one
/// column and not in three.
Page _railPage() {
  Map<String, Object?> card(int i) => _el(
    'button',
    id: 'card$i',
    style: {
      'display': 'block',
      'height': '80px',
      'background-color': 'rgb(255, 255, 255)',
      ..._border('1px'),
      ..._ease,
    },
    states: {
      'card$i:hover': const {
        'style': {'background-color': 'rgb(241, 245, 249)'},
      },
    },
    text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
    kids: ['Card $i'],
  );

  return _page(
    'w8_rail',
    _html(
      html: const {'background-color': 'rgb(248, 250, 252)'},
      kids: [
        _el(
          'div',
          id: 'shell',
          style: const {'display': 'block', 'min-height': '100vh'},
          ranges: const [
            {
              'min': 1024,
              'max': null,
              'style': {'display': 'flex'},
            },
          ],
          kids: [
            ..._radios(),
            _el(
              'aside',
              id: 'rail',
              style: const {
                'display': 'none',
                'position': 'sticky',
                'top': '0px',
                'width': '240px',
                'height': '100vh',
                'flex-shrink': '0',
                'background-color': 'rgb(15, 23, 42)',
              },
              text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
              ranges: const [
                {
                  'min': 1024,
                  'max': null,
                  'style': {'display': 'block'},
                },
              ],
              states: const {
                'pick_b:checked': {
                  'style': {'display': 'block'},
                },
              },
              kids: ['Rail'],
            ),
            _el(
              'main',
              id: 'main',
              style: {
                'display': 'block',
                'flex-grow': '1',
                'flex-basis': '0%',
                'min-width': '0px',
                ..._padding('16px'),
              },
              kids: [
                ..._panels(),
                _el(
                  'div',
                  id: 'cards',
                  style: const {
                    'display': 'grid',
                    'grid-template-columns': 'repeat(1, minmax(0px, 1fr))',
                    'column-gap': '16px',
                    'row-gap': '16px',
                  },
                  ranges: const [
                    {
                      'min': 1024,
                      'max': null,
                      'style': {'grid-template-columns': 'repeat(3, minmax(0px, 1fr))'},
                    },
                  ],
                  kids: [for (var i = 0; i < 12; i++) card(i)],
                ),
              ],
            ),
            _el(
              'nav',
              id: 'dock',
              style: const {
                'display': 'block',
                'position': 'fixed',
                'left': '0px',
                'right': '0px',
                'bottom': '0px',
                'height': '48px',
                'z-index': '40',
                'background-color': 'rgb(255, 255, 255)',
              },
              text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
              ranges: const [
                {
                  'min': 1024,
                  'max': null,
                  'style': {'display': 'none'},
                },
              ],
              kids: ['Dock'],
            ),
          ],
        ),
      ],
    ),
  );
}

/// Tabs in a bar fixed to the foot of the window, that over 1024px are a column
/// in the page: one element built in two places, each with its own layout.
Page _tabsPage() => _page(
  'w8_tabs',
  _html(
    kids: [
      _el(
        'div',
        id: 'shell',
        style: const {'display': 'block'},
        ranges: const [
          {
            'min': 1024,
            'max': null,
            'style': {'display': 'flex'},
          },
        ],
        kids: [
          ..._radios(),
          _el(
            'nav',
            id: 'tabs',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'position': 'fixed',
              'left': '0px',
              'right': '0px',
              'bottom': '0px',
              'height': '64px',
              'z-index': '40',
              'background-color': 'rgb(255, 255, 255)',
            },
            ranges: const [
              {
                'min': 1024,
                'max': null,
                'style': {'position': 'static', 'flex-direction': 'column', 'width': '240px', 'height': '400px'},
              },
            ],
            kids: [
              for (final name in const ['Home', 'Search', 'Profile'])
                _el(
                  'button',
                  id: 'tab_$name',
                  style: const {
                    'display': 'block',
                    'flex-grow': '1',
                    'flex-basis': '0%',
                    'background-color': 'rgb(255, 255, 255)',
                    ..._ease,
                  },
                  ranges: const [
                    {
                      'min': 1024,
                      'max': null,
                      'style': {'flex-grow': '0', 'flex-basis': 'auto', 'height': '48px'},
                    },
                  ],
                  states: {
                    'tab_$name:hover': const {
                      'style': {'background-color': 'rgb(241, 245, 249)'},
                    },
                  },
                  text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
                  kids: [name],
                ),
            ],
          ),
          _el(
            'main',
            id: 'main',
            style: const {'display': 'block', 'flex-grow': '1', 'height': '900px'},
            kids: _panels(),
          ),
        ],
      ),
    ],
  ),
);

/// A red backdrop fixed to the window, then a blue card in a main column at
/// 'z-index: 10', in a shell with a background of its own or with none.
Page _backdropPage(String id, {required bool shellPaints, String zIndex = '0'}) => _page(
  id,
  _html(
    html: const {'background-color': 'rgb(0, 128, 0)'},
    kids: [
      _el(
        'div',
        id: 'shell',
        style: {
          'display': 'block',
          'position': 'relative',
          'min-height': '100vh',
          if (shellPaints) 'background-color': 'rgb(255, 255, 0)',
        },
        kids: [
          _el(
            'div',
            id: 'glow',
            style: {
              'display': 'block',
              'position': 'fixed',
              'top': '0px',
              'left': '0px',
              'right': '0px',
              'height': '300px',
              'z-index': zIndex,
              'pointer-events': 'none',
              'background-color': 'rgb(255, 0, 0)',
            },
          ),
          _el(
            'main',
            id: 'main',
            style: {'display': 'block', 'position': 'relative', 'z-index': '10', ..._padding('20px')},
            kids: [
              _el(
                'div',
                id: 'card',
                style: const {'display': 'block', 'height': '900px', 'background-color': 'rgb(0, 0, 255)'},
              ),
            ],
          ),
          _el(
            'nav',
            id: 'bar',
            style: const {
              'display': 'block',
              'position': 'fixed',
              'left': '0px',
              'right': '0px',
              'bottom': '0px',
              'height': '50px',
              'z-index': '40',
              'background-color': 'rgb(0, 255, 255)',
            },
          ),
        ],
      ),
    ],
  ),
);

/// A 1500 tall column with a 60 tall 'sticky; bottom: 0' bar at its foot.
Page _barPage(String id, {required String html, required String body}) => _page(
  id,
  _html(
    html: {'overflow-x': html},
    body: {'overflow-x': body},
    kids: [
      _el(
        'div',
        id: 'shell',
        style: const {'display': 'block'},
        kids: [
          _el(
            'div',
            id: 'tall',
            style: const {'display': 'block', 'height': '1500px', 'background-color': 'rgb(0, 0, 255)'},
          ),
          _el(
            'nav',
            id: 'bar',
            style: const {
              'display': 'block',
              'position': 'sticky',
              'bottom': '0px',
              'height': '60px',
              'z-index': '30',
              'background-color': 'rgb(255, 0, 0)',
            },
          ),
        ],
      ),
    ],
  ),
);

const _lines = 'XXXX\nXXXX\nXXXX\nXXXX\nXXXX';

/// Five lines in a '<textarea>' two lines tall, over a sibling.
Page _textareaPage() => _page(
  'w8_textarea',
  _html(
    kids: [
      _el(
        'div',
        id: 'form',
        style: const {'display': 'flex', 'flex-direction': 'column', 'width': '300px'},
        kids: [
          _el(
            'textarea',
            id: 'note',
            attrs: const {'rows': '2'},
            style: const {'display': 'inline-block', 'width': '100%', 'box-sizing': 'border-box'},
            control: const {'kind': 'textarea', 'value': _lines, 'disabled': false, 'placeholder': null},
            text: const {
              'font-size': '14px',
              'line-height': '22.75px',
              'color': 'rgb(255, 0, 0)',
              'white-space': 'pre-wrap',
              'overflow-wrap': 'break-word',
            },
            kids: [_lines],
          ),
          _el('div', id: 'after', style: const {'display': 'block', 'height': '100px'}),
        ],
      ),
    ],
  ),
);

final _pages = [
  _bordersPage(),
  _svgPage(),
  _railPage(),
  _tabsPage(),
  _backdropPage('w8_backdrop', shellPaints: true),
  _backdropPage('w8_backdrop_bare', shellPaints: false),
  _backdropPage('w8_backdrop_behind', shellPaints: true, zIndex: '-1'),
  _barPage('w8_bar_held', html: 'hidden', body: 'hidden'),
  _barPage('w8_bar_free', html: 'visible', body: 'hidden'),
  _barPage('w8_bar_clip', html: 'clip', body: 'clip'),
  _textareaPage(),
];

/// What the emitted screens do when built, laid out and drawn.
const _liveTest = r'''
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w8_pack/w8_pack.dart';

const _shot = Key('shot');

Future<void> _show(WidgetTester tester, Widget screen, Size size) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: size),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(key: _shot, child: screen),
      ),
    ),
  );
  await tester.pump();
  expect(tester.takeException(), isNull, reason: '$screen at $size');
}

/// The colour drawn at a point, as 0xAARRGGBB.
Future<int Function(double, double)> _pixels(WidgetTester tester) async {
  final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
  final (image, bytes) = (await tester.runAsync(() async {
    final image = await box.toImage();
    return (image, (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!);
  }))!;
  return (x, y) {
    final at = (y.toInt() * image.width + x.toInt()) * 4;
    int c(int i) => bytes.getUint8(at + i);
    return c(3) << 24 | c(0) << 16 | c(1) << 8 | c(2);
  };
}

Finder _painted(int color) => find.byWidgetPredicate((w) => w is ColoredBox && w.color == Color(color));

Future<void> _scrollBy(WidgetTester tester, double dy) async {
  final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(tester.getCenter(find.byKey(_shot)));
  await tester.sendEventToBinding(wheel.scroll(Offset(0, dy)));
  await tester.pumpAndSettle();
}

void main() {
  const phone = Size(390, 600);

  testWidgets('Fix 1: a border that animates is counted once', (tester) async {
    await _show(tester, const W8Borders(), phone);
    final red = _painted(0xFFDC2626);
    List<double> tops() => [for (var i = 0; i < 3; i++) tester.getRect(red.at(i)).top];
    // 2 + 16 + 40 + 16 + 2 is 76 for each bordered box, and 72 for the bare one.
    expect(tops(), [18, 94, 168]);
    expect(tester.getRect(find.text('Chip')).topLeft, const Offset(18, 242));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(380, 590));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(red.at(1)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The second box's border is 6 wide now: 84 tall.
    expect(tops(), [18, 98, 176]);
  });

  testWidgets('Fix 2: a fluid SVG answers its height before it is laid out', (tester) async {
    for (final width in const [320.0, 390.0, 768.0, 1024.0, 1440.0]) {
      await _show(tester, const W8Svg(), Size(width, 600));
      expect(tester.getRect(_painted(0xFF040506)).height, 160);
      expect(tester.getRect(_painted(0xFF070809)).top, 12 + 20 + 8 + 160 + 8);
    }
    final map = tester.renderObject<RenderBox>(
      find.ancestor(of: find.byType(LayoutBuilder), matching: find.byType(Stack)).first,
    );
    expect(map.getDryLayout(const BoxConstraints(maxWidth: 200)), const Size(200, 160));
    expect(map.getDryLayout(const BoxConstraints()).isFinite, isTrue);
  });

  testWidgets('Fix 3: each width has its own layout under one scroller', (tester) async {
    for (final width in const [390.0, 820.0]) {
      await _show(tester, const W8Rail(), Size(width, 800));
      expect(find.text('Rail'), findsNothing);
      expect(tester.getRect(find.text('Dock')).bottom, 800);
      expect(find.text('First panel'), findsOneWidget);
      expect(tester.getRect(find.text('Card 1')).left, tester.getRect(find.text('Card 0')).left);
      expect(tester.getRect(find.text('Card 1')).top - tester.getRect(find.text('Card 0')).top, 98);
    }
    await tester.tap(find.text('Show Second'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Rail'), findsOneWidget);
    expect(find.text('Second panel'), findsOneWidget);
    await _show(tester, const W8Rail(), const Size(1280, 300));
    final (first, second) = (tester.getRect(find.text('Card 0')), tester.getRect(find.text('Card 1')));
    expect(second.top, first.top);
    expect(second.left, greaterThan(first.left));
    final rail = tester.getRect(find.text('Rail')).top;
    await _scrollBy(tester, 60);
    expect(tester.getRect(find.text('Card 0')).top, first.top - 60);
    expect(tester.getRect(find.text('Rail')).top, rail);
  });

  testWidgets('Fix 3: an element built in two places keeps a layout for each', (tester) async {
    await _show(tester, const W8Tabs(), phone);
    var (home, search) = (tester.getRect(find.text('Home')), tester.getRect(find.text('Search')));
    expect(home.top, greaterThan(500));
    expect(search.top, home.top);
    expect(search.left, greaterThan(home.left));
    await _show(tester, const W8Tabs(), const Size(1280, 800));
    (home, search) = (tester.getRect(find.text('Home')), tester.getRect(find.text('Search')));
    expect(home.top, lessThan(48));
    expect(search.top, home.top + 48);
    expect(search.center.dx, lessThan(240));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: search.center);
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Fix 4: a fixed backdrop is under the flow that follows it', (tester) async {
    const red = 0xFFFF0000, blue = 0xFF0000FF, yellow = 0xFFFFFF00, green = 0xFF008000, cyan = 0xFF00FFFF;
    for (final (screen, edge, below) in const [
      (W8Backdrop(), red, yellow),
      (W8BackdropBare(), red, green),
      // Under zero it is behind the shell's background too.
      (W8BackdropBehind(), yellow, yellow),
    ]) {
      await _show(tester, screen, phone);
      for (final scrolled in const [false, true]) {
        if (scrolled) await _scrollBy(tester, 200);
        final at = await _pixels(tester);
        final reason = '$screen, scrolled: $scrolled';
        expect(at(10, 290), edge, reason: reason);
        expect(at(10, 310), below, reason: reason);
        expect(at(100, 100), blue, reason: reason);
        expect(at(100, 580), cyan, reason: reason);
      }
    }
  });

  testWidgets('Fix 5: a sticky bar is held by the box that is its scroll container', (tester) async {
    final bar = _painted(0xFFFF0000);
    await _show(tester, const W8BarHeld(), phone);
    expect(tester.getRect(bar).top, 1500);
    await _scrollBy(tester, 2000);
    expect(tester.getRect(bar).bottom, 600);
    // The body's overflow is the window's where the root has none, and a clip
    // is no scroll container.
    for (final screen in const [W8BarFree(), W8BarClip()]) {
      await _show(tester, screen, phone);
      expect(tester.getRect(bar).bottom, 600, reason: '$screen');
    }
  });

  testWidgets('Fix 6: a textarea cuts the lines past its rows', (tester) async {
    await _show(tester, const W8Textarea(), phone);
    final at = await _pixels(tester);
    bool inked(double y) => [for (var x = 2.0; x < 60; x++) at(x, y)].contains(0xFFFF0000);
    // Lines 22.75 tall, two of them in the box.
    expect([inked(12), inked(34), inked(57), inked(80)], [true, true, false, false]);
    await tester.tapAt(const Offset(20, 10));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(EditableText), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
''';

void main() {
  group('Wave 8 correctness pack', () {
    test('Fix 1: an even border comes off the padding, a border that widens is tweened', () {
      final code = _emit(_bordersPage());
      expect(code, contains('AnimatedDecoratedBox('));
      expect(code, contains(RegExp(r'AnimatedContainer\([^;]*?padding: [^;(]*\.all\(16\)')));

      // Standalone runtime (`useCssBoxRuntime: false`) emits TweenAnimationBuilder + DecorationTween.
      final legacyCode = _emit(
        _bordersPage(),
        options: const Options(
          states: true,
          plain: true,
          fillFrame: true,
          sourceShapeOnly: true,
          splitStyles: true,
          webLinks: true,
          foldRepeats: true,
          useCssBoxRuntime: false,
        ),
      );
      expect(legacyCode, contains('DecorationTween('));
      expect(legacyCode, contains(RegExp(r'DecoratedBox\(\s*decoration: value,\s*child: child')));
    });

    test('Fix 2: the scaled SVG stands on a box of its own height', () {
      final code = _emit(_svgPage());
      expect(code, contains(RegExp(r'Positioned\.fill\(\s*child: LayoutBuilder\(')));
      expect(code, contains('LimitedBox('));
    });

    test('Fix 3: a rail that sticks over some widths leaves one root scroller', () {
      final code = _emit(_railPage());
      expect(RegExp(r'\b(ScrollBox|SingleChildScrollView)\(').allMatches(code), hasLength(1));
      expect("'Rail'".allMatches(code), hasLength(1));
    });

    test('Fix 3: an element one tree holds over two runs of widths keeps its form over each', () {
      final emitter = Emitter(_railPage(), Tokens(), options: _options);
      Ref page(String text) => Ref(
        Call('Text', pos: [Lit.string(text)]),
        hint: 'page',
        forced: false,
        id: 'page',
      );
      Call scroller(String name, X child) => Call(name, named: {'child': child});
      final [rest, state] = emitter.hoistForTest(
        Call(
          'Stack',
          named: {
            'children': ListX([
              Cond('$viewportWidth >= 1024', scroller('ScrollBox', page('wide'))),
              Cond('$viewportWidth < 1024', scroller('SingleChildScrollView', page('narrow'))),
            ]),
          },
        ),
        scroller('ScrollBox', page('wide')),
      );
      X inside(X x) => (x as Call).named['child']!;
      final items = ((rest as Call).named['children']! as ListX).items.cast<Cond>();
      final shared = inside(items.first.item) as Ref;
      // One widget wherever it stands, so its state and its class are one.
      expect(inside(items.last.item), same(shared));
      expect(inside(state), same(shared));
      final code = shared.body.render(false);
      expect(code, allOf(contains(">= lg ? 'wide' : "), contains("'narrow'")));
    });

    test('Fix 4: a fixed box is built under the flow only where CSS paints it there', () {
      final painted = _emit(_backdropPage('w8_backdrop', shellPaints: true));
      expect(painted, contains('FixedLayer('));
      expect(painted.indexOf('0xFFFF0000'), lessThan(painted.indexOf('0xFF0000FF')));
      expect(painted.indexOf('0xFF0000FF'), lessThan(painted.indexOf('0xFF00FFFF')));
      final raised = _emit(_backdropPage('w8_backdrop', shellPaints: true, zIndex: '20'));
      expect(raised, isNot(contains('FixedLayer(')));
      expect(raised.indexOf('0xFF0000FF'), lessThan(raised.indexOf('0xFFFF0000')));
    });

    test('Fix 5: no Sticky where the scroll container never scrolls', () {
      expect(_emit(_barPage('w8_bar', html: 'hidden', body: 'hidden')), isNot(contains('Sticky')));
      expect(_emit(_barPage('w8_bar', html: 'visible', body: 'hidden')), contains('Sticky('));
      expect(_emit(_barPage('w8_bar', html: 'clip', body: 'clip')), contains('Sticky('));
    });

    test('referenceOnly keeps its sticky boxes and its one layer over the page', () {
      const reference = Options(referenceOnly: true, plain: false);
      expect(
        _emit(
          _barPage('w8_bar', html: 'hidden', body: 'hidden'),
          options: reference,
        ),
        contains('Sticky('),
      );
      final code = _emit(_backdropPage('w8_backdrop', shellPaints: true), options: reference);
      expect('FixedLayer('.allMatches(code), hasLength(1));
      expect(code.indexOf('0xFF0000FF'), lessThan(code.indexOf('0xFFFF0000')));
    });

    test('the emitted screens analyze clean, and lay out and draw as CSS says', () {
      final dir = Directory.systemTemp.createTempSync('h2f_w8_pack_');
      addTearDown(() => dir.deleteSync(recursive: true));
      writePackage(_pages, dir.path, name: 'w8_pack', options: _options);
      File('${dir.path}/test/live_test.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(_liveTest);

      ProcessResult flutter(List<String> args) => Process.runSync(_flutter, args, workingDirectory: dir.path);
      var got = flutter(['pub', 'get', '--offline']);
      if (got.exitCode != 0) got = flutter(['pub', 'get']);
      expect(got.exitCode, 0, reason: '${got.stdout}\n${got.stderr}');
      final analyzed = flutter(['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings']);
      expect(analyzed.exitCode, 0, reason: '${analyzed.stdout}\n${analyzed.stderr}');
      final tested = flutter(['test', 'test/live_test.dart']);
      expect(tested.exitCode, 0, reason: '${tested.stdout}\n${tested.stderr}');
    }, timeout: const Timeout(Duration(minutes: 5)));
  });
}
