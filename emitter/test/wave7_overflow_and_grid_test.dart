/// Wave 7: no width between 320 and 1440 overflows, and more grids and lines of
/// flex items are stock Flutter. Each layout is checked as code, then drawn at
/// ten widths beside the reference lowering, whose css_box lays out as CSS does.
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/fonts.dart' show isMonoFamily, typicalAdvance;
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _plain = Options(plain: true, states: true);
const _reference = Options(plain: true, states: true, referenceOnly: true);
const _widths = [320, 375, 390, 640, 768, 800, 900, 1024, 1280, 1440];

Map<String, Object?> _el(
  String id,
  Map<String, String> style, {
  String tag = 'div',
  List<Object> kids = const [],
  Map<int, Map<String, String>> from = const {},
  Map<String, String>? attrs,
  String? svg,
}) => {
  'id': id,
  'tag': tag,
  'attrs': ?attrs,
  'style': {'display': 'block', 'box-sizing': 'border-box', ...style},
  if (from.isNotEmpty)
    'ranges': [
      for (final (i, e) in from.entries.indexed)
        {'min': e.key, if (i + 1 < from.length) 'max': from.keys.elementAt(i + 1) - 1, 'style': e.value},
    ],
  'svg': ?svg,
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

Map<String, Object?> _text(
  String id,
  String text, {
  Map<String, String> style = const {},
  bool cut = false,
  Map<int, Map<String, String>> from = const {},
}) => {
  ..._el(
    id,
    {
      if (cut) ...{
        'overflow-x': 'hidden',
        'overflow-y': 'hidden',
        'text-overflow': 'ellipsis',
        'text-wrap-mode': 'nowrap',
      },
      ...style,
    },
    tag: 'span',
    kids: [text],
    from: from,
  ),
  'text': {
    'font-size': '14px',
    'line-height': '20px',
    'color': 'rgb(20, 20, 20)',
    'font-family': 'Arial',
    'white-space': cut ? 'nowrap' : 'normal',
  },
};

Map<String, Object?> _box(String id, int width, int height, {Map<String, String> style = const {}}) => _el(id, {
  'width': '${width}px',
  'height': '${height}px',
  'flex-shrink': '0',
  'background-color': 'rgb(200, 40, 40)',
  ...style,
});

/// A box as wide as its column.
Map<String, Object?> _bar(String id, int height) =>
    _el(id, {'height': '${height}px', 'flex-shrink': '0', 'background-color': 'rgb(40, 40, 200)'});

const _row = {'display': 'flex', 'flex-direction': 'row'};
const _column = {'display': 'flex', 'flex-direction': 'column'};
const _between = {..._row, 'align-items': 'center', 'justify-content': 'space-between'};
const _card = {
  'background-color': 'rgb(240, 240, 240)',
  'padding-top': '12px',
  'padding-left': '12px',
  'padding-right': '12px',
  'padding-bottom': '12px',
};

/// [kids] with their text set in [family].
List<Object> _inFont(List<Object> kids, String family) {
  Object? set(Object? v) => switch (v) {
    Map() => {for (final e in v.entries) '${e.key}': e.key == 'font-family' ? family : set(e.value)},
    List() => [for (final k in v) set(k)],
    _ => v,
  };
  return [for (final k in kids) set(k)!];
}

Page _page(String id, List<Object> kids, {int width = 390, List<Object> fonts = const []}) {
  final states = <String, List<Object?>>{};
  void index(Object? k) {
    if (k is! Map) return;
    for (final key in (k['states'] as Map? ?? const {}).keys) {
      (states[key as String] ??= []).add(k['id']);
    }
    (k['children'] as List? ?? const []).forEach(index);
  }

  kids.forEach(index);
  return Page.fromJson({
    'viewport': {'width': width, 'height': 844},
    if (fonts.isNotEmpty) 'fonts': fonts,
    if (states.isNotEmpty) 'stateIndex': states,
    'root': _el('body', {'padding-left': '16px', 'padding-right': '16px'}, tag: 'body', kids: kids),
  }, id: id);
}

/// What scrolls in the rest of a column of a stated height, no less deep than
/// that: its lines have [style], and [hover] while the pointer is over them.
List<Object> _chat({
  Map<String, String> style = const {},
  Map<String, String>? hover,
  Map<int, Map<String, String>> from = const {},
}) => [
  _el(
    'shell',
    {..._column, 'height': '400px'},
    kids: [
      _box('head', 200, 40),
      _el(
        'log',
        {'flex-grow': '1', 'flex-basis': '0px', 'min-height': '0px', 'overflow-y': 'auto'},
        from: from,
        kids: [
          {
            ..._el(
              'lines',
              {..._column, 'min-height': '100%', 'justify-content': 'space-evenly', 'row-gap': '16px', ...style},
              kids: [_text('a', 'Hello'), _text('b', 'Hi')],
            ),
            if (hover != null)
              'states': {
                'lines:hover': {'style': hover},
              },
          },
        ],
      ),
    ],
  ),
];

/// A grid of [cells] cards: one column, then [columns] from 768px on.
List<Object> _grid(String columns, List<Map<String, Object?>> cells) => [
  _el(
    'grid',
    {'display': 'grid', 'grid-template-columns': 'minmax(0, 1fr)', 'column-gap': '16px', 'row-gap': '16px'},
    kids: cells,
    from: {
      768: {'grid-template-columns': columns},
    },
  ),
];

Map<String, Object?> _cell(
  String id,
  String text, {
  Map<String, String> style = const {},
  Map<int, Map<String, String>> from = const {},
}) => _el(id, {..._card, ...style}, kids: [_text('${id}t', text)], from: from);

const _photo = '<svg viewBox="0 0 200 100" xmlns="http://www.w3.org/2000/svg"><rect width="200" height="100"/></svg>';

/// The layouts, by what they are named after: some also in a font no host has,
/// as Arial is on Linux, and one in a font as wide as it is high.
final Map<String, List<Object>> _layouts = {
  ..._arial,
  for (final name in _anyHost) '$name-unknown': _inFont(_arial[name]!, _unknown),
  'cut-and-word-square': _inFont(_arial['cut-and-word']!, 'Ahem'),
};

const _unknown = 'NotInstalledSans';
const _anyHost = ['label-value', 'pushed-to-the-end', 'cut-and-word', 'beside'];

final Map<String, List<Object>> _arial = {
  // Rows that a font wider than the page's own would overflow.
  'label-value': [
    _el(
      'row',
      {..._between, 'column-gap': '12px'},
      kids: [_text('a', 'Estimated delivery'), _text('b', 'Tomorrow before noon')],
    ),
  ],
  'narrowest-window': [
    _el('row', _between, kids: [_text('a', 'Delivery and set'), _text('b', 'Tuesday')]),
  ],
  'pushed-to-the-end': [
    _el(
      'row',
      {..._row, 'align-items': 'center', 'column-gap': '8px'},
      kids: [
        _box('dot', 20, 20),
        _text('a', 'Weekly summary report'),
        _text('b', 'View all details', style: {'margin-left': 'auto'}),
      ],
    ),
  ],
  'capped-share': [
    _el(
      'page',
      {'width': 'min(100% - 36px, 1250px)', 'margin-left': 'auto', 'margin-right': 'auto'},
      kids: [
        _el('row', _between, kids: [_text('a', 'Collection'), _text('b', 'Cart items')]),
      ],
    ),
  ],
  'cut-and-word': [
    _el(
      'bar',
      {..._between, 'height': '64px'},
      kids: [
        _el(
          'path',
          {..._row, 'min-width': '0px', 'align-items': 'center', 'column-gap': '8px'},
          kids: [
            _box('dot', 24, 20),
            _text('team', 'Web platform', cut: true),
            _text('slash', '/'),
            _text('here', 'Issues'),
          ],
        ),
        _box('new', 160, 34),
      ],
    ),
  ],
  // Words that keep their width leave the first text some in their own font.
  'short-words': [
    _el(
      'row',
      {..._row, 'column-gap': '8px'},
      kids: [_text('a', 'Web platform'), _text('b', 'Issues'), _text('c', 'Settings'), _box('new', 90, 34)],
    ),
  ],
  'beside': [
    _el(
      'row',
      {..._row, 'align-items': 'normal', 'column-gap': '3px'},
      kids: [
        _el('a', {'width': '33%', 'height': '35px'}),
        _text('b', 'Monthly recurring revenue'),
      ],
    ),
  ],
  'low-table-cell': [
    _el(
      'table',
      {'display': 'table', 'width': '100%', 'border-collapse': 'collapse'},
      tag: 'table',
      kids: [
        _el(
          'tbody',
          {'display': 'table-row-group'},
          tag: 'tbody',
          kids: [
            _el(
              'tr',
              {'display': 'table-row'},
              tag: 'tr',
              kids: [
                for (final (id, text) in const [('td1', 'Bid'), ('td2', 'Ask')])
                  _el(id, {'display': 'table-cell', 'height': '12px'}, tag: 'td', kids: [_text('${id}t', text)]),
              ],
            ),
          ],
        ),
      ],
    ),
  ],
  // Heights by a ratio, asked for by the row round them.
  'ratio-card': [
    _el(
      'grid',
      {'display': 'grid', 'grid-template-columns': 'repeat(2, minmax(0px, 1fr))', 'column-gap': '16px'},
      kids: [
        _el(
          'card',
          _card,
          kids: [
            _el('photo', {'width': '80px', 'aspect-ratio': '2 / 1', 'background-color': 'rgb(9, 9, 9)'}),
            _text('t1', 'Riley'),
          ],
        ),
        _cell('c2', 'Short'),
      ],
    ),
    _text('after', 'After'),
  ],
  // Grids.
  'equal-columns': _grid('repeat(3, minmax(0px, 1fr))', [_cell('a', 'One'), _cell('b', 'Two'), _cell('c', 'Three')]),
  'equal-rows': _grid('repeat(2, minmax(0px, 1fr))', [
    _cell('a', 'One'),
    _cell('b', 'Two'),
    _cell('c', 'Three'),
    _cell('d', 'Four'),
  ]),
  'side-and-rest': _grid('240px minmax(0px, 1fr)', [_cell('a', 'Side'), _cell('b', 'Rest')]),
  'by-weight': _grid('1.25fr 1fr', [_cell('a', 'Wide'), _cell('b', 'Less')]),
  // Lines of flex items.
  'reversed': [
    _el(
      'row',
      {..._row, 'flex-direction': 'row-reverse', 'align-items': 'flex-end', 'column-gap': '8px'},
      kids: [_box('dot', 32, 32), _text('a', 'You')],
    ),
  ],
  'reversed-words': [
    _el(
      'row',
      {..._row, 'flex-direction': 'row-reverse', 'column-gap': '8px'},
      kids: [_text('a', 'You'), _text('b', 'And me')],
    ),
  ],
  'reversed-pads': [
    _el(
      'row',
      {..._row, 'flex-direction': 'row-reverse'},
      kids: [
        for (final id in const ['a', 'b'])
          _el(
            id,
            {'flex-grow': '1', 'flex-basis': '0%', 'padding-left': '4px', 'padding-right': '30px'},
            kids: [_text('${id}t', id.toUpperCase())],
          ),
      ],
    ),
  ],
  'avatars': [
    _el(
      'row',
      _row,
      kids: [
        _box('a', 28, 28, style: {'margin-right': '-8px'}),
        _box('b', 28, 28, style: {'margin-right': '-8px', 'background-color': 'rgb(40, 200, 40)'}),
        _box('c', 28, 28),
      ],
    ),
  ],
  'parted-shares': [
    _el(
      'row',
      {..._row, 'justify-content': 'space-between'},
      kids: [
        for (final id in const ['a', 'b', 'c']) _el(id, {'width': '30%'}, kids: [_text('${id}t', id.toUpperCase())]),
      ],
    ),
  ],
  'whole-height': [
    _el(
      'bar',
      {..._row, 'height': '64px', 'align-items': 'center', 'column-gap': '16px'},
      kids: [
        _text('a', 'Ridge'),
        _el(
          'tab',
          {
            ..._row,
            'height': '100%',
            'align-items': 'center',
            'border-bottom-width': '2px',
            'border-bottom-style': 'solid',
            'border-bottom-color': 'rgb(0, 120, 120)',
          },
          kids: [_text('b', 'Overview')],
        ),
      ],
    ),
  ],
  'chat': _chat(),
  'chat-centred': _chat(style: {'max-width': '300px', 'margin-left': 'auto', 'margin-right': 'auto'}),
  'chat-narrow': _chat(style: {'width': '200px'}),
  'chat-capped': _chat(style: {'width': 'min(100% - 36px, 600px)', 'margin-left': 'auto', 'margin-right': 'auto'}),
  'chat-tint-hover': _chat(hover: {'background-color': 'rgb(200, 220, 240)'}),
  'chat-hover': _chat(hover: {'padding-top': '40px'}),
  'chat-low-hover': _chat(hover: {'min-height': '50%'}),
  'chat-free-hover': _chat(hover: {'min-height': '0px'}),
  'chat-padded': _chat(
    from: {
      768: {'padding-top': '24px'},
    },
  ),
  'chat-whole': _chat(
    from: {
      768: {'overflow-y': 'visible'},
    },
  ),
  'bubble': [
    _el(
      'row',
      {..._row, 'align-items': 'flex-end', 'column-gap': '8px'},
      kids: [
        _box('dot', 32, 32),
        _el(
          'say',
          {..._card, 'max-width': '60%'},
          kids: [_text('a', 'I updated the cover for our project and sent it over to the whole team')],
        ),
      ],
    ),
  ],
  'short-list': [
    _el(
      'shell',
      {..._column, 'height': '300px'},
      kids: [
        _bar('head', 64),
        _el(
          'list',
          {'min-height': '0px', 'overflow-y': 'auto'},
          kids: [
            for (var i = 0; i < 6; i++) _text('r$i', 'Line $i', style: {'height': '60px'}),
          ],
        ),
        _bar('foot', 40),
      ],
    ),
  ],
};

/// Lines whose items shrink less evenly than CSS shrinks them where the font is
/// too wide for them, so that only what overflows is looked for there.
final _loose = {
  'label-value',
  'narrowest-window',
  'pushed-to-the-end',
  'capped-share',
  'cut-and-word',
  'cut-and-word-square',
  'beside',
  for (final name in _anyHost) '$name-unknown',
};

String _emit(String id, List<Object> kids, {Options options = _plain, int width = 390}) =>
    (Emitter(_page(id, kids, width: width), Tokens(), options: options)..lower()).render();

String _code(String name, {Options options = _plain, int width = 390}) =>
    _emit(name, _layouts[name]!, options: options, width: width);

int _count(String code, String widget) => RegExp('\\b$widget\\(').allMatches(code).length;

final _cssBox = RegExp(r'\b(FlexLine|FlexCell|AutoEdges|Tracks|TrackCell)\(');

String _className(String id) => id.split('-').map((w) => w[0].toUpperCase() + w.substring(1)).join();

void main() {
  group('a row with a font too wide for it', () {
    test('has a text that gives way where its texts fit in their own font alone', () {
      for (final name in const ['label-value', 'label-value-unknown']) {
        final code = _code(name);
        expect(code, isNot(contains(_cssBox)), reason: name);
        expect(code, contains('Flexible('), reason: name);
      }
    });

    test('is lowered alike whether the host has the font or not', () {
      for (final name in _anyHost) {
        final code = _code(name);
        expect(_emit(name, _inFont(_layouts[name]!, _unknown)).replaceAll(_unknown, 'Arial'), code, reason: name);
        // Named by a page read elsewhere, with a file that is not here.
        final page = _page(
          name,
          _layouts[name]!,
          fonts: [
            {'family': 'Arial', 'file': '/not/here/Arial.ttf', 'weight': '400', 'style': 'normal'},
          ],
        );
        final elsewhere = (Emitter(page, Tokens(), options: _plain)..lower()).render();
        expect(elsewhere, isNot(contains(_cssBox)), reason: name);
        expect(_count(elsewhere, 'Flexible'), _count(code, 'Flexible'), reason: name);
      }
    });

    test('is reckoned by classes of characters in a font that is not at hand', () {
      double wide(String s, {bool mono = false}) =>
          s.runes.fold(0.0, (a, codePoint) => a + typicalAdvance(codePoint, mono: mono));
      expect(wide('Estimated delivery'), closeTo(8.17, 0.05), reason: "Arial's own, in ems");
      expect(wide('ill'), lessThan(wide('mom')));
      expect(wide('ill', mono: true), wide('mom', mono: true));
      expect(wide('\u{4E2D}\u{6587}'), 2, reason: 'full-width glyphs');
      for (final list in const ['JetBrains Mono', "'SFMono-Regular', Menlo, monospace", 'Courier New', 'Fira Code']) {
        expect(isMonoFamily(list), isTrue, reason: list);
      }
      for (final list in const ['Arial, sans-serif', 'Monotype Corsiva', 'Encode Sans']) {
        expect(isMonoFamily(list), isFalse, reason: list);
      }
    });

    test('is reckoned at the narrowest window of its band', () {
      // 322px of text in 343px of room at 375, but in 288px at 320.
      expect(_count(_code('narrowest-window', width: 375), 'Flexible'), 1);
    });

    test('gives way beside an auto margin too', () {
      for (final name in const ['pushed-to-the-end', 'pushed-to-the-end-unknown']) {
        final code = _code(name);
        expect(code, isNot(contains(_cssBox)), reason: name);
        expect(code, contains('Expanded('), reason: name);
      }
    });

    test('is reckoned in the room a width of min(100% - 36px, 1250px) leaves', () {
      // 280px of text in 288px of room, less the 36px.
      expect(_count(_code('capped-share'), 'Flexible'), 1);
    });

    test('gives way in a second item where cutting the first is not enough', () {
      for (final name in const ['cut-and-word', 'cut-and-word-unknown']) {
        final code = _code(name);
        expect(code, isNot(contains(_cssBox)), reason: name);
        expect(_count(code, 'Flexible'), 3, reason: '$name: the path, the text cut at its edge and the word after it');
      }
    });

    test('gives way in every text where they do not fit in their own font either', () {
      final code = _code('cut-and-word-square');
      expect(code, isNot(contains(_cssBox)));
      expect(_count(code, 'Flexible'), 4, reason: 'the path and its three texts');
    });

    test('is a FlexLine where only its first text would have to be broken', () {
      expect(_code('short-words'), contains('FlexLine('));
    });
  });

  test('the height of a table cell is the least it has', () {
    expect(_code('low-table-cell'), isNot(contains(RegExp(r'SizedBox\([^)]*height: 12'))));
  });

  group('a box of a stated width and a ratio', () {
    test('has its exact height stated in a card of a stretched row', () {
      final code = _code('ratio-card');
      expect(code, contains('IntrinsicHeight('));
      expect(code, contains('width: 80, height: 40'));
      expect(code, isNot(contains('AspectRatio(')));
    });

    test('is an AspectRatio alone where nothing asks for its depth', () {
      final code = _emit('alone', [
        _el('photo', {'width': '80px', 'aspect-ratio': '2 / 1', 'background-color': 'rgb(9, 9, 9)'}),
      ]);
      expect(code, isNot(contains('height: 40')));
    });

    test('under its own shadow is as tall as its ratio makes it', () {
      final code = _emit('shadow', [
        _el(
          'row',
          _between,
          kids: [
            _text('a', '68'),
            _el(
              'photo',
              {'width': '146px', 'filter': 'drop-shadow(rgba(255, 196, 124, 0.32) 0px 12px 22px)', 'flex-shrink': '0'},
              tag: 'svg',
              svg: _photo,
            ),
          ],
        ),
      ]);
      expect(code, contains('AspectRatio('));
      expect(code, isNot(contains('IntrinsicHeight(')));
    });
  });

  group('a grid of one column that has more in a wide window', () {
    for (final (name, texts) in const [
      ('equal-columns', ['One', 'Two', 'Three']),
      ('equal-rows', ['One', 'Two', 'Three', 'Four']),
      ('side-and-rest', ['Side', 'Rest']),
      ('by-weight', ['Wide', 'Less']),
    ]) {
      test('is a Column and Rows: $name', () {
        final code = _code(name);
        expect(code, isNot(contains(_cssBox)));
        expect(code, contains('Expanded('));
        for (final text in texts) {
          expect(
            RegExp("'$text'").allMatches(code).length,
            lessThanOrEqualTo(2),
            reason: 'one card, whatever is round it',
          );
        }
        expect(_count(code, 'Container'), lessThanOrEqualTo(texts.length + 1), reason: 'the cards are shared by both');
      });
    }

    test('keeps its Tracks where rows share a content-sized column', () {
      final code = _emit(
        'auto-column',
        _grid('auto minmax(0px, 1fr)', [_cell('a', 'One'), _cell('b', 'Two'), _cell('c', 'Three'), _cell('d', 'Four')]),
      );
      expect(code, contains('Tracks('));
    });

    test('keeps its Tracks where an item spans rows', () {
      final code = _emit(
        'bento',
        _grid('repeat(3, minmax(0px, 1fr))', [
          _cell(
            'a',
            'One',
            from: {
              768: {'grid-row-start': 'span 2', 'grid-row-end': 'span 2'},
            },
          ),
          _cell('b', 'Two'),
          _cell('c', 'Three'),
          _cell('d', 'Four'),
          _cell('e', 'Five'),
        ]),
      );
      expect(code, contains('Tracks('));
    });

    test('keeps its Tracks where the number of columns follows from the room', () {
      final code = _emit(
        'auto-fit',
        _grid('repeat(auto-fit, minmax(200px, 1fr))', [_cell('a', 'One'), _cell('b', 'Two')]),
      );
      expect(code, contains('Tracks('));
    });
  });

  group('a line of flex items is stock Flutter', () {
    void stock(String name) {
      expect(_code(name), isNot(contains(_cssBox)));
      expect(_code(name, options: _reference), contains('FlexLine('));
    }

    test('from right to left', () {
      stock('reversed');
      expect(_code('reversed'), contains('textDirection: .rtl'));
    });

    test('from right to left with items as tall as the line', () => stock('reversed-words'));

    test('from right to left with the padding of its items on their own sides', () {
      stock('reversed-pads');
      final code = _code('reversed-pads').replaceAll(RegExp(r'\s+'), ' ');
      expect(code, matches(RegExp(r"SizedBox\(width: 30\).*'A'.*SizedBox\(width: 4\).*SizedBox\(width: 30\).*'B'")));
    });

    test('where boxes lie over one another', () {
      stock('avatars');
      expect(_code('avatars'), contains('widthFactor: 20 / 28'));
    });

    test('where shares of it are parted', () {
      stock('parted-shares');
      expect(_count(_code('parted-shares'), 'Spacer'), 2);
    });

    test('where an item is as tall as the line', () => stock('whole-height'));

    test('where it is at least as deep as what it scrolls in', () {
      for (final name in const ['chat', 'chat-centred', 'chat-narrow', 'chat-capped']) {
        stock(name);
        expect(_code(name), contains('minHeight: box.maxHeight'));
      }
    });

    test('and stays as deep while a state changes something else of it', () {
      for (final name in const ['chat-tint-hover', 'chat-hover']) {
        stock(name);
        final code = _code(name);
        expect(code, contains('Hovered.value'));
        expect(_count(code, 'LayoutBuilder'), 1);
        expect('box.maxHeight'.allMatches(code), hasLength(1));
      }
    });

    test('where a share is stated under its logical name', () {
      for (final (logical, physical) in const [('max-inline-size', 'max-width'), ('inline-size', 'width')]) {
        String line(Map<String, String> share) => _emit('logical', [
          _el(
            'row',
            {..._row, 'align-items': 'flex-end', 'column-gap': '8px'},
            kids: [
              _box('dot', 32, 32),
              _el('say', share, kids: [_text('a', 'I updated the cover')]),
            ],
          ),
        ]);
        final code = line({logical: '60%'});
        expect(code, isNot(contains(_cssBox)));
        expect(code, line({physical: '60%'}));
        // The later of two declarations counts, by whichever name.
        expect(line({physical: '20%', logical: '60%'}), code);
      }
    });

    test('where an item is no wider than a share of it', () {
      stock('bubble');
      expect(_code('bubble'), contains('* 0.6 - 19.2'));
    });

    test('where the one item that shrinks scrolls', () {
      stock('short-list');
      expect(_code('short-list'), contains('Flexible('));
    });

    test('but not where a heading of a stated height shrinks with what scrolls', () {
      final code = _emit('squeezed', [
        _el(
          'shell',
          {..._column, 'height': '300px'},
          kids: [
            _el('head', {'height': '64px'}, kids: [_text('h', 'Inbox')]),
            _el(
              'list',
              {'min-height': '0px', 'overflow-y': 'auto'},
              kids: [
                for (var i = 0; i < 6; i++) _text('r$i', 'Line $i', style: {'height': '60px'}),
              ],
            ),
          ],
        ),
      ]);
      expect(code, contains('FlexLine('));
    });

    test('but not where text broken into lines may hang out of the height stated', () {
      final code = _emit('hanging', [
        _el(
          'row',
          {..._row, 'align-items': 'flex-end', 'height': '40px'},
          kids: [
            _box('a', 60, 20),
            _el('b', {'max-width': '40%'}, kids: [_text('t', 'New download report Riley Chen')]),
          ],
        ),
      ]);
      expect(code, contains('FlexLine('));
    });

    test('nor where a narrow window would break a word of the item that gives way', () {
      final code = _emit('squeezed-word', [
        _el('row', {..._row, 'column-gap': '4%'}, kids: [_text('a', 'Riley Chen'), _box('b', 270, 20)]),
      ]);
      expect(code, contains('FlexLine('));
    });

    test('and an item of a stated height is no wider than it is beside the next', () {
      for (final name in const ['beside', 'beside-unknown']) {
        final code = _code(name);
        expect(code, isNot(contains('FlexLine(')), reason: name);
        expect(code, contains('widthFactor: 1'), reason: name);
        expect(RegExp(r'Align\(').allMatches(code).length, RegExp(r'widthFactor: 1').allMatches(code).length);
      }
    });

    test('but not where a state may reorder its items', () {
      final code = _emit('stateful', [
        _el(
          'row',
          {..._row, 'column-gap': '1%'},
          kids: [
            {
              ..._box('a', 40, 20),
              'states': {
                'a:hover': {
                  'style': {'order': '1'},
                },
              },
            },
            _box('b', 40, 20),
          ],
        ),
      ]);
      expect(code, contains('FlexLine('));
    });
  });

  test('no layout overflows at any width, and each is laid out as css_box lays it out', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave7_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    Future<Map<String, dynamic>> draw(String name, Options options) async {
      final dir = '${tmp.path}/$name';
      writePackage([for (final e in _layouts.entries) _page(e.key, e.value)], dir, name: name, options: options);
      File('$dir/test/wave7_test.dart').writeAsStringSync('''
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$name/$name.dart';

void main() {
  final drawn = <String, Object>{};
  tearDownAll(() => File('drawn.json').writeAsStringSync(jsonEncode(drawn)));
  final layouts = <String, Widget Function()>{
${[for (final id in _layouts.keys) "    '$id': ${_className(id)}.new,"].join('\n')}
  };
  for (final MapEntry(key: id, value: build) in layouts.entries) {
    for (final width in $_widths) {
      testWidgets('\$id \$width', (tester) async {
        tester.view.physicalSize = Size(width.toDouble(), 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(WidgetsApp(color: const Color(0xFFFFFFFF), builder: (context, _) => build()));
        await tester.pump();
        if (id.endsWith('-hover')) {
          final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: Offset.zero);
          // At the top of what scrolls, under a head of 40px.
          await mouse.moveTo(const Offset(100, 45));
          await tester.pumpAndSettle();
        }
        final error = tester.takeException();
        final boxes = <Object>[];
        void visit(RenderObject o) {
          // css_box draws some of the text itself.
          if (o is RenderParagraph || (o is RenderBox && o.runtimeType.toString() == 'RenderInlineFlow')) {
            final at = (o as RenderBox).localToGlobal(Offset.zero);
            boxes.add([o is RenderParagraph ? o.text.toPlainText() : null, at.dx, at.dy, o.size.height]);
            return;
          }
          o.visitChildren(visit);
        }

        visit(tester.renderObject(find.byType(WidgetsApp)));
        drawn['\$id \$width'] = {'error': error?.toString().split('\\n').first, 'boxes': boxes};
      });
    }
  }
}
''');
      var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: dir);
      if (pub.exitCode != 0) pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: dir);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final run = await Process.run(_flutter, ['test', '--no-pub', 'test/wave7_test.dart'], workingDirectory: dir);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      return jsonDecode(File('$dir/drawn.json').readAsStringSync()) as Map<String, dynamic>;
    }

    final stock = await draw('wave7_stock', _plain);
    final css = await draw('wave7_css', _reference);
    expect(stock, hasLength(_layouts.length * _widths.length));
    for (final MapEntry(key: at, value: drawn) in stock.entries) {
      expect(drawn['error'], isNull, reason: at);
      if (_loose.contains(at.split(' ').first)) continue;
      final boxes = drawn['boxes'] as List, want = css[at]['boxes'] as List;
      expect(boxes, hasLength(want.length), reason: at);
      for (final (i, box) in boxes.indexed) {
        if (want[i][0] != null) expect(box[0], want[i][0], reason: at);
        for (final j in const [1, 2, 3]) {
          expect(box[j] as num, closeTo(want[i][j] as num, 0.01), reason: '$at: ${box[0]}');
        }
      }
    }
    // The pointer was over the lines.
    for (final name in const ['chat-hover', 'chat-low-hover', 'chat-free-hover']) {
      expect(stock['$name 390']['boxes'], isNot(stock['chat 390']['boxes']), reason: name);
    }
    // The photo is 40px tall in a card padded by 12, over a line of 20.
    for (final width in _widths) {
      final after = (stock['ratio-card $width']['boxes'] as List).singleWhere((b) => b[0] == 'After');
      expect(after[2], 12 + 40 + 20 + 12, reason: 'at $width');
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
