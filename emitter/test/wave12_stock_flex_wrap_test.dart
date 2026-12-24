/// Wave 12: flex rows, wrapping lines and stretched cards lowered to stock
/// widgets. Each layout is checked as code, in every band and state, then drawn
/// from 320 to 1440 beside the reference lowering, and at 320, 390 and 1440 with
/// text set 1.3 and 1.5 times as large, where nothing may overflow.
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _plain = Options(plain: true, states: true);
const _reference = Options(plain: true, states: true, referenceOnly: true);
const _widths = [320, 375, 390, 639, 640, 768, 1024, 1440];
final _large = [
  for (final w in [320, 390, 1440])
    for (final s in [1.15, 1.3, 1.5]) (w, s),
];

typedef _Json = Map<String, Object?>;

_Json _el(
  String id,
  Map<String, String> style, {
  String tag = 'div',
  List<Object> kids = const [],
  Map<String, String> wide = const {},
  Map<String, String> hover = const {},
}) => {
  'id': id,
  'tag': tag,
  'style': {'display': 'block', 'box-sizing': 'border-box', ...style},
  if (wide.isNotEmpty)
    'ranges': [
      {'min': 640, 'max': null, 'style': wide},
    ],
  if (hover.isNotEmpty)
    'states': {
      '$id:hover': {'style': hover},
    },
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

/// [text], in lines [line] high, its own size and 6 where that is not given.
_Json _text(
  String id,
  String text, {
  Map<String, String> style = const {},
  bool nowrap = false,
  num size = 14,
  num? line,
}) => {
  ..._el(id, {if (nowrap) 'text-wrap-mode': 'nowrap', ...style}, tag: 'span', kids: [text]),
  'text': {
    'font-size': '${size}px',
    'line-height': '${line ?? size + 6}px',
    'color': 'rgb(20, 20, 20)',
    'font-family': 'Arial',
    'white-space': nowrap ? 'nowrap' : 'normal',
  },
};

/// An empty box, a round one where [round].
_Json _mark(String id, int size, {bool round = false}) => _el(id, {
  'width': '${size}px',
  'height': '${size}px',
  'background-color': 'rgb(200, 40, 40)',
  if (round)
    for (final at in const ['top-left', 'top-right', 'bottom-left', 'bottom-right']) 'border-$at-radius': '9999px',
});

const _row = {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center'};
const _stretch = {'display': 'flex', 'flex-direction': 'row', 'align-items': 'stretch'};
const _column = {'display': 'flex', 'flex-direction': 'column'};
const _between = {'justify-content': 'space-between'};
const _grows = {'flex-grow': '1', 'flex-basis': '0%', 'min-width': '0px'};
const _framed = {
  'background-color': 'rgb(240, 240, 240)',
  'padding-top': '12px',
  'padding-left': '12px',
  'padding-right': '12px',
  'padding-bottom': '12px',
};

/// A card of a carousel, of a title and a caption in lines of [line] px.
_Json _slide(int i, {num line = 19.25, String caption = 'Evening Camp', Map<String, String> hover = const {}}) => _el(
  'slide$i',
  {
    ..._framed,
    'width': '176px',
    'flex-shrink': '0',
    if (hover.isNotEmpty) 'box-shadow': 'rgba(0, 0, 0, 0.6) 0px 18px 36px -16px',
  },
  hover: hover,
  kids: [
    _text('title$i', i == 1 ? 'Clear Ridge' : 'Trail $i', line: line, style: {'display': 'block'}),
    _text('caption$i', i == 1 ? caption : 'Rest', size: 12, line: 16.5, style: {'display': 'block'}),
  ],
);

_Json _carousel(List<_Json> slides) => _el(
  'port',
  {'overflow-x': 'auto', 'overflow-y': 'hidden'},
  kids: [
    _el('line', {..._stretch, 'column-gap': '10px'}, kids: slides),
  ],
);

/// A card of a picture and a body that takes the rest of it, its title at the
/// top and its price at the bottom.
_Json _card(int i, String title) => _el(
  'card$i',
  {..._column, 'background-color': 'rgb(226, 238, 255)'},
  kids: [
    _el('photo$i', {'height': '80px', 'flex-shrink': '0', 'background-color': 'rgb(120, 160, 90)'}),
    _el(
      'body$i',
      {
        ..._column,
        ..._between,
        'flex-grow': '1',
        'flex-shrink': '1',
        'flex-basis': '0%',
        'row-gap': '12px',
        for (final side in const ['top', 'left', 'right', 'bottom']) 'padding-$side': '16px',
      },
      kids: [_text('name$i', title, line: 24.75, size: 18), _text('price$i', '\$${48 + i}.00', line: 20)],
    ),
  ],
);

final Map<String, List<Object>> _layouts = {
  // 1. Lines of a fraction of a pixel, side by side in cards as deep as the
  // deepest of them.
  'slides': [
    _carousel([for (var i = 0; i < 4; i++) _slide(i)]),
  ],
  'slides-even': [
    _carousel([for (var i = 0; i < 4; i++) _slide(i, line: 20)]),
  ],
  'slides-wrap': [
    _carousel([
      for (var i = 0; i < 4; i++) _slide(i, caption: 'An evening camp by the lake, with a fire and the stars above it'),
    ]),
  ],
  'slides-rise': [
    _carousel([
      for (var i = 0; i < 4; i++) _slide(i, hover: {'translate': '0px calc(-2px)'}),
    ]),
  ],

  // 2. A dot, or a picture, beside its label, in a pill as wide as they are.
  'dot-pill': [
    _el(
      'line',
      {..._row, 'column-gap': '12px'},
      kids: [
        _el(
          'pill',
          {..._row, ..._framed, 'display': 'inline-flex', 'column-gap': '6px'},
          kids: [_mark('dot', 8, round: true), _text('label', 'Live now, two rooms')],
        ),
        _text('after', 'Join', nowrap: true),
      ],
    ),
  ],
  // An item in the way of the next, and in none's.
  'tokens': [
    for (final (i, (a, b)) in const [('1,420', '(12)'), ('−2.4%', '€138.39'), ('72°', '3 × 4')].indexed)
      _el('line$i', {..._row, ..._between}, kids: [_text('a$i', a), _text('b$i', b)]),
  ],
  // Two short texts parted in half a grid.
  'pair-in-grid': [
    _el(
      'grid',
      {'display': 'grid', 'grid-template-columns': 'repeat(2, minmax(0px, 1fr))', 'column-gap': '12px'},
      kids: [
        for (var i = 0; i < 2; i++)
          _el(
            'cell$i',
            _framed,
            kids: [
              _el(
                'line$i',
                {..._row, ..._between},
                kids: [_text('k$i', 'Bid', size: 12), _text('v$i', '1.42', size: 12)],
              ),
            ],
          ),
      ],
    ),
  ],
  // A label cut short beside a figure that is not.
  'cut-label': [
    _el(
      'line',
      {..._row, ..._between, 'column-gap': '8px'},
      kids: [
        _text(
          'label',
          'Quarterly recurring revenue by region',
          nowrap: true,
          style: {'overflow-x': 'hidden', 'overflow-y': 'hidden', 'text-overflow': 'ellipsis', 'min-width': '0px'},
        ),
        _text('value', '\$1,480', nowrap: true),
      ],
    ),
  ],
  // An axis that keeps its width beside a plot that starts from nothing.
  'plot-axis': [
    _el(
      'line',
      {..._stretch, 'column-gap': '12px'},
      kids: [
        _el('ticks', _column, kids: [_text('hi', '100', size: 11), _text('lo', '0', size: 11)]),
        _el('plot', {..._grows, 'height': '80px', 'background-color': 'rgb(220, 230, 250)'}),
      ],
    ),
  ],
  // A column on a phone, and a line of the same items past it.
  'turns': [
    _el(
      'line',
      {..._column, 'row-gap': '12px'},
      wide: {'flex-direction': 'row', 'align-items': 'center', 'column-gap': '12px'},
      kids: [
        _el('words', _grows, kids: [_text('title', 'A quiet room over the garden with a door of its own')]),
        _el('badge', {..._framed, 'flex-shrink': '0'}, kids: [_text('open', 'Open', nowrap: true)]),
      ],
    ),
  ],
  // Items that share what the line is short of by their sizes.
  'shares': [
    _el(
      'line',
      {..._row, ..._between, 'column-gap': '8px'},
      kids: [
        _text('a', 'Steady pace for the ascent on Tuesday, calm landing'),
        _text('b', 'Two high-leverage engineering trails lead the morning'),
      ],
    ),
  ],
  // Two that give way in a line measured by them.
  'measured-shares': [
    _el(
      'line',
      {..._row, ..._between, 'flex-wrap': 'wrap', 'column-gap': '12px', 'row-gap': '12px'},
      kids: [
        _text('left', 'From the shelter'),
        _el(
          'actions',
          {..._row, 'column-gap': '10px'},
          kids: [
            _el('skip', _framed, kids: [_text('skipt', 'Skip Card')]),
            _el('next', _framed, kids: [_text('nextt', 'Verify & Advance the deck')]),
          ],
        ),
      ],
    ),
  ],
  // A mark with no room left for it, in an item that starts from nothing.
  'no-room': [
    _el(
      'line',
      {..._row, 'width': '140px', 'column-gap': '12px'},
      kids: [
        _el(
          'who',
          {..._row, ..._grows, 'column-gap': '12px'},
          kids: [
            {
              ..._mark('orb', 40),
              'style': {...(_mark('orb', 40)['style']! as Map<String, String>), 'flex-shrink': '0'},
            },
            _el('words', _grows, kids: [_text('w', 'On', nowrap: true)]),
          ],
        ),
        _el('meter', {'width': '100px', 'height': '20px', 'flex-shrink': '0', 'background-color': 'rgb(40, 90, 200)'}),
      ],
    ),
  ],

  // 3. Chips that wrap, in an item as wide as its content.
  'chips': [
    _el(
      'line',
      {..._row, 'align-items': 'flex-start', 'column-gap': '12px'},
      kids: [
        _mark('icon', 24),
        _el(
          'side',
          _grows,
          kids: [
            _el(
              'chips',
              {..._row, 'flex-wrap': 'wrap', 'column-gap': '8px', 'row-gap': '8px'},
              kids: [
                for (final (i, label) in const ['Free returns', 'Same day', 'Verified', 'New', 'Limited run'].indexed)
                  _el('chip$i', _framed, kids: [_text('label$i', label, nowrap: true)]),
              ],
            ),
          ],
        ),
      ],
    ),
  ],
  'chips-measured': [
    _el(
      'line',
      {..._row, ..._between, 'flex-wrap': 'wrap', 'column-gap': '12px'},
      kids: [
        _el(
          'chips',
          {..._row, ..._framed, 'flex-wrap': 'wrap', 'column-gap': '8px', 'row-gap': '8px'},
          kids: [
            for (final (i, l) in const ['One', 'Two', 'Three'].indexed) _text('c$i', l, nowrap: true),
          ],
        ),
        _text('end', 'End', nowrap: true),
      ],
    ),
  ],

  // 4. Cards as deep as the deepest of their row.
  'cards': [
    _el(
      'grid',
      {'display': 'grid', 'grid-template-columns': 'minmax(0px, 1fr)', 'column-gap': '16px', 'row-gap': '16px'},
      wide: {'grid-template-columns': 'repeat(2, minmax(0px, 1fr))'},
      kids: [
        _card(0, 'Merino rib'),
        _card(1, 'A quilted jacket for the cold end of the year, in two colours and long sleeves'),
        _card(2, 'Clip'),
      ],
    ),
  ],
  'whole-area': [
    _el(
      'grid',
      {'display': 'grid', 'grid-template-columns': 'auto 1fr', 'column-gap': '16px'},
      kids: [
        _mark('photo', 96),
        _el(
          'text',
          {..._column, ..._framed, ..._between, 'height': '100%'},
          kids: [_text('t', 'Harbour', line: 19.25), _text('d', 'Open', line: 16.5, size: 12)],
        ),
      ],
    ),
  ],
  'whole-inside': [
    _el(
      'grid',
      {'display': 'grid', 'grid-template-columns': 'auto 1fr', 'column-gap': '16px'},
      kids: [
        _mark('photo', 96),
        _el(
          'cell',
          {},
          kids: [
            _el(
              'text',
              {..._column, ..._framed, ..._between, 'height': '100%'},
              kids: [_text('t', 'Harbour', line: 19.25), _text('d', 'Open', line: 16.5, size: 12)],
            ),
          ],
        ),
      ],
    ),
  ],
  // A grid of a stated height, whose rows are what that leaves.
  'bars': [
    _el(
      'grid',
      {
        'display': 'grid',
        'grid-template-columns': 'repeat(3, minmax(0px, 1fr))',
        'height': '56px',
        'align-items': 'flex-end',
        'column-gap': '8px',
      },
      kids: [
        for (var i = 0; i < 3; i++)
          _el(
            'bar$i',
            {..._column, 'height': '100%', 'justify-content': 'flex-end', 'row-gap': '4px'},
            kids: [
              _el('fill$i', {'height': '${20 + 8 * i}px', 'background-color': 'rgb(60, 120, 200)'}),
              _text('day$i', 'Mo', size: 11, line: 14),
            ],
          ),
      ],
    ),
  ],
};

Page _page(String id) {
  final hovers = <String>[];
  void walk(Object? n) {
    if (n is! _Json) return;
    if (n['states'] != null) hovers.add(n['id']! as String);
    for (final k in (n['children'] as List?) ?? const []) {
      walk(k);
    }
  }

  final body = _el('body', {'padding-left': '16px', 'padding-right': '16px'}, tag: 'body', kids: _layouts[id]!);
  walk(body);
  return Page.fromJson({
    'viewport': {'width': 390, 'height': 844},
    'bands': [0, 640],
    if (hovers.isNotEmpty)
      'stateIndex': {
        for (final h in hovers) '$h:hover': [h],
      },
    'root': body,
  }, id: id);
}

String _emitted(String id, [Options options = _plain]) {
  final dir = Directory.systemTemp.createTempSync('h2f_w12_');
  try {
    emitPages([_page(id)], dir.path, options);
    return [
      for (final f in dir.listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && !f.path.endsWith('css_states.dart')) f.readAsStringSync(),
    ].join('\n');
  } finally {
    dir.deleteSync(recursive: true);
  }
}

final _codes = <String, String>{};
String _code(String id) => _codes[id] ??= _emitted(id);

String _className(String id) => id.split('-').map((w) => w[0].toUpperCase() + w.substring(1)).join();

/// That each of [ids] is made of stock widgets alone, along and down.
void _expectStock(Iterable<String> ids, {String? holds}) {
  for (final id in ids) {
    for (final made in const ['FlexLine(', 'FlexCell(', 'Tracks(']) {
      expect(_code(id), isNot(contains(made)), reason: id);
    }
    if (holds != null) expect(_code(id), contains(holds), reason: id);
  }
}

void main() {
  test('every lowering keeps the invariants, at rest and in its states', () {
    for (final id in _layouts.keys) {
      for (final options in const [_plain, _reference]) {
        final dir = Directory.systemTemp.createTempSync('h2f_w12_');
        try {
          expect(verifyEmitterInvariants(emitPages([_page(id)], dir.path, options)), isEmpty, reason: id);
        } finally {
          dir.deleteSync(recursive: true);
        }
      }
    }
  });

  group('cards as deep as the deepest beside them', () {
    test('are a Row under IntrinsicHeight where each text is one line', () {
      _expectStock(const ['slides', 'slides-even'], holds: 'IntrinsicHeight(child: Row(');
    });

    test('keep their FlexLine where a line of a fraction of a pixel may wrap', () {
      expect(_code('slides-wrap'), contains('FlexLine('));
    });

    test('are one line at rest and hovered', () {
      expect('FlexLine('.allMatches(_code('slides-rise')), hasLength(1));
      expect(_code('slides-rise'), isNot(contains('IntrinsicHeight(')));
    });
  });

  group('a line of a dot, a figure or a label', () {
    test('is a Row, its label Flexible', () {
      _expectStock(const ['dot-pill', 'tokens', 'pair-in-grid', 'cut-label', 'plot-axis'], holds: 'Row(');
      expect(_code('dot-pill'), contains('mainAxisSize: .min'));
      expect(_code('dot-pill'), contains('Flexible('));
      expect(_code('cut-label'), contains('Flexible('));
      expect(_code('tokens'), isNot(contains('Flexible(')));
      expect(_code('plot-axis'), contains('Expanded('));
    });

    test('is a Flex of either direction where the bands turn it', () {
      _expectStock(const ['turns'], holds: 'Flex(direction: (width >= 640 ? .horizontal : .vertical)');
    });

    test('keeps its FlexLine where two items share what it is short of', () {
      expect(_code('shares'), contains('FlexLine('));
    });

    test('keeps its FlexLine where a Row of shares would be measured wide', () {
      expect(_code('measured-shares'), contains('FlexLine('));
    });

    test('is no Row where a mark that keeps its width has no room', () {
      // The line in the item has less room than its mark and its gap.
      expect(_code('no-room'), contains('FlexCell(grow: 1'));
    });
  });

  test('chips that wrap are a Wrap where nothing asks how wide they are', () {
    _expectStock(const ['chips'], holds: 'Wrap(');
  });

  group('a column stretched to its row', () {
    test('parts its items as a Column that is measured in no height', () {
      final code = _code('cards');
      expect(code, contains('Column(mainAxisSize: .min, mainAxisAlignment: .spaceBetween'));
      // What shares the height out does so in a card as deep as its row, which
      // an IntrinsicHeight gives an end; one over another, it takes its own.
      expect(code, contains('IntrinsicHeight(child: Row(crossAxisAlignment: .stretch'));
      expect('Expanded(flex: (width >= 640 ? 1 : 0)'.allMatches(code), hasLength(3));
      expect(code, isNot(contains('Tracks(')));
    });

    test('is a Column where 100% is all of its area', () {
      _expectStock(const ['whole-area', 'whole-inside'], holds: 'mainAxisAlignment: .spaceBetween');
    });

    test('leaves a line set larger the room it takes past what it answered', () {
      for (final id in const ['whole-area', 'whole-inside', 'plot-axis']) {
        expect(_code(id), contains('maxHeight: double.infinity, fit: .deferToChild, child: Column('), reason: id);
      }
    });

    test('keeps its FlexLine in a grid of a stated height', () {
      expect(_code('bars'), contains('FlexLine(direction: .vertical, mainAxisAlignment: .end'));
    });
  });

  test('the reference lowering takes none of it', () {
    for (final id in _layouts.keys) {
      final code = _emitted(id, _reference);
      expect(code, isNot(contains('OverflowBox(')), reason: id);
      expect(code, anyOf(contains('FlexLine('), contains('Tracks(')), reason: id);
    }
  });

  test('nothing overflows, larger text or not, and the page is laid out as CSS has it', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave12_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    Future<Map<String, dynamic>> draw(String name, Options options) async {
      final dir = '${tmp.path}/$name';
      writePackage([for (final id in _layouts.keys) _page(id)], dir, name: name, options: options);
      File('$dir/test/wave12_test.dart').writeAsStringSync('''
import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$name/$name.dart';

void main() {
  // The font the test harness draws in is as wide as it is high.
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'];
    final font = File('\$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
    if (!font.existsSync()) return;
    final bytes = font.readAsBytesSync();
    await (FontLoader('Arial')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });
  final drawn = <String, Object>{};
  tearDownAll(() => File('drawn.json').writeAsStringSync(jsonEncode(drawn)));
  final layouts = <String, Widget Function()>{
${[for (final id in _layouts.keys) "    '$id': ${_className(id)}.new,"].join('\n')}
  };
  for (final MapEntry(key: id, value: build) in layouts.entries) {
    for (final (width, scale) in <(int, double)>[
      for (final w in $_widths) (w, 1.0),
      ${[for (final (w, s) in _large) '($w, $s)'].join(', ')},
    ]) {
      testWidgets('\$id \$width \$scale', (tester) async {
        tester.view.physicalSize = Size(width.toDouble(), 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final errors = <String>[];
        final was = FlutterError.onError;
        FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\\n').first);
        await tester.pumpWidget(WidgetsApp(color: const Color(0xFFFFFFFF), builder: (context, _) => build()));
        await tester.pump();
        FlutterError.onError = was;
        final boxes = <Object>[];
        void visit(RenderObject o) {
          if (const {'RenderParagraph', 'RenderInlineFlow', 'RenderLineBox'}.contains('\${o.runtimeType}')) {
            final at = (o as RenderBox).localToGlobal(Offset.zero);
            boxes.add([at.dx, at.dy, o.size.height]);
            return;
          }
          o.visitChildren(visit);
        }

        visit(tester.renderObject(find.byType(WidgetsApp)));
        drawn['\$id \$width \$scale'] = {'errors': errors, 'boxes': boxes};
      });
    }
  }
}
''');
      var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: dir);
      if (pub.exitCode != 0) pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: dir);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final run = await Process.run(_flutter, ['test', '--no-pub', 'test/wave12_test.dart'], workingDirectory: dir);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      return jsonDecode(File('$dir/drawn.json').readAsStringSync()) as Map<String, dynamic>;
    }

    final stock = await draw('wave12_stock', _plain);
    final css = await draw('wave12_css', _reference);
    expect(stock, hasLength(_layouts.length * (_widths.length + _large.length)));
    final wrong = <String>[];
    for (final MapEntry(key: at, value: drawn) in stock.entries) {
      for (final e in drawn['errors'] as List) {
        wrong.add('$at: $e');
      }
      if (!at.endsWith(' 1.0')) continue;
      final boxes = drawn['boxes'] as List, want = css[at]['boxes'] as List;
      if (boxes.length != want.length) {
        wrong.add('$at: ${boxes.length} texts, not ${want.length}');
        continue;
      }
      for (final (i, box) in boxes.indexed) {
        final off = [
          for (final j in const [0, 1, 2]) ((box[j] as num) - (want[i][j] as num)).abs(),
        ];
        // A line of a fraction of a pixel is drawn on a whole one.
        if (off[0] > 0.5 || off[1] > 1 || off[2] > 1) wrong.add('$at: text $i at $box, not ${want[i]}');
      }
    }
    expect(wrong, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 6)));
}
