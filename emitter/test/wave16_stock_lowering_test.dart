/// Wave 16A: lines, labels, grids, tables, scrollers and inline text lowered to
/// stock widgets, and the text style a page starts from. Each layout is checked
/// as code, then drawn from 320 to 1440 beside the reference lowering, and at
/// 320, 390 and 1440 with text set 1.3 and 1.5 times as large, where nothing
/// may overflow.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _tmp = Directory.systemTemp.createTempSync('h2f_w16_');

const _plain = Options(plain: true, states: true);
const _reference = Options(plain: true, states: true, referenceOnly: true);
const _widths = [320, 375, 390, 639, 640, 768, 1024, 1440];
final _larger = [
  for (final w in [320, 390, 1440])
    for (final s in [1.15, 1.3, 1.5]) (w, s),
];

/// A TrueType file whose glyphs, the characters in [ranges], are each [advance]
/// thousandths of an em wide; with a `wght` axis where [wght] is given.
String _font(String name, List<(int, int)> ranges, {int advance = 500, (int, int, int)? wght}) {
  final file = File('${_tmp.path}/$name');
  if (file.existsSync()) return file.path;
  final head = ByteData(54)
    ..setUint32(0, 0x00010000)
    ..setUint16(18, 1000);
  final hhea = ByteData(36)
    ..setUint32(0, 0x00010000)
    ..setInt16(4, 800)
    ..setInt16(6, -200)
    ..setUint16(34, 2);
  final hmtx = ByteData(8)
    ..setUint16(0, advance)
    ..setUint16(4, advance);
  // Every character is glyph 1: a group of its own in a format 12 table.
  final chars = [
    for (final (from, to) in ranges)
      for (var c = from; c <= to; c++) c,
  ];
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
  final tables = {'cmap': cmap, 'head': head, 'hhea': hhea, 'hmtx': hmtx};
  if (wght case (final least, final own, final most)) {
    tables['fvar'] = ByteData(36)
      ..setUint32(0, 0x00010000)
      ..setUint16(4, 16)
      ..setUint16(8, 1)
      ..setUint16(10, 20)
      ..setUint32(16, 0x77676874)
      ..setInt32(20, least << 16)
      ..setInt32(24, own << 16)
      ..setInt32(28, most << 16);
  }
  final out = BytesBuilder();
  final directory = ByteData(12 + 16 * tables.length)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, tables.length);
  var at = directory.lengthInBytes;
  for (final (i, e) in tables.entries.indexed) {
    for (var k = 0; k < 4; k++) {
      directory.setUint8(12 + 16 * i + k, e.key.codeUnitAt(k));
    }
    directory
      ..setUint32(20 + 16 * i, at)
      ..setUint32(24 + 16 * i, e.value.lengthInBytes);
    at += e.value.lengthInBytes;
  }
  out.add(directory.buffer.asUint8List());
  for (final t in tables.values) {
    out.add(t.buffer.asUint8List());
  }
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(out.takeBytes());
  return file.path;
}

const _ascii = (0x20, 0x7E);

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
const _column = {'display': 'flex', 'flex-direction': 'column'};
const _between = {'justify-content': 'space-between', 'column-gap': '12px'};
const _pill = {
  'display': 'inline-flex',
  'align-items': 'center',
  'background-color': 'rgb(230, 230, 250)',
  'padding-left': '10px',
  'padding-right': '10px',
  'padding-top': '4px',
  'padding-bottom': '4px',
};
const _zeroTrack = 'minmax(0px, 1fr)';

_Json _card(int i, [Map<String, String> style = const {}, Map<String, String> wide = const {}]) => _el(
  'card$i',
  {
    'background-color': 'rgb(240, 240, 240)',
    for (final side in const ['top', 'left', 'right', 'bottom']) 'padding-$side': '12px',
    ...style,
  },
  wide: wide,
  kids: [
    _text('name$i', i.isEven ? 'Trail $i' : 'A longer name for trail $i', line: 20, style: {'display': 'block'}),
  ],
);

/// A paragraph whose words and [mark] stand on the same lines.
_Json _said(String id, _Json mark) => {
  ..._text(id, 'Orders sent ', line: 24, size: 16, style: {'display': 'block'}),
  'children': [
    {'text': 'Orders sent '},
    mark,
    {'text': ' today reach the depot before the evening collection'},
  ],
};

const _label = 'Quarterly revenue by region and channel';
const _svg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path fill="currentColor" d="M0 0h16v16H0z"/></svg>';

/// A table as wide as its room, of a name and two figures a row.
_Json _table({String longest = 'Rye flour', int pad = 8}) => _el(
  't',
  {'display': 'table', 'width': '100%'},
  tag: 'table',
  kids: [
    _el(
      'tb',
      {'display': 'table-row-group'},
      tag: 'tbody',
      kids: [
        for (final (i, r) in [
          [longest, '120 g', '3.40'],
          const ['Salt', '9 g', '0.10'],
        ].indexed)
          _el(
            'tr$i',
            {'display': 'table-row'},
            tag: 'tr',
            kids: [
              for (final (j, t) in r.indexed)
                {
                  ..._text(
                    'td$i$j',
                    t,
                    line: 20,
                    style: {'display': 'table-cell', 'padding-left': '${pad}px', 'padding-right': '${pad}px'},
                  ),
                  'tag': 'td',
                },
            ],
          ),
      ],
    ),
  ],
);

/// A face whose every letter is half as wide as it is high.
final _plainFace = _font('Plain.ttf', [_ascii]);

/// [table] with its text in the face `Face` at [weight].
List<Object> _inFace(_Json table, String weight) {
  _Json walk(_Json n) => {
    ...n,
    if (n['text'] case final Map<String, String> t) 'text': {...t, 'font-family': 'Face', 'font-weight': weight},
    'children': [for (final k in n['children']! as List) k is _Json && k['tag'] != null ? walk(k) : k],
  };
  return [walk(table)];
}

final Map<String, List<Object>> _layouts = {
  // Labels of one line, a fraction of a pixel deep.
  'pill-link': [
    _el(
      'col',
      {..._column, 'align-items': 'center'},
      kids: [
        _el('pill', _pill, kids: [_text('go', 'Explore our work', line: 19.25, nowrap: true)]),
        _text('sub', 'Since 2019', line: 17.5, nowrap: true),
      ],
    ),
  ],
  'cut-label': [
    _el(
      'row',
      {..._row, 'column-gap': '8px'},
      kids: [
        _mark('dot', 8),
        _text(
          'cut',
          _label,
          line: 19.25,
          nowrap: true,
          style: {
            'display': 'block',
            'min-width': '0px',
            'overflow-x': 'hidden',
            'overflow-y': 'hidden',
            'text-overflow': 'ellipsis',
          },
        ),
      ],
    ),
  ],
  // Lines of items.
  'fit-chips': [
    _el(
      'chips',
      {..._row, 'flex-wrap': 'wrap', 'column-gap': '8px', 'row-gap': '8px'},
      kids: [
        for (final (i, t) in const ['All media', 'Prints', 'Ceramics', 'Lighting', 'Textiles'].indexed)
          _el('chip$i', {..._pill, 'min-width': 'fit-content'}, kids: [_text('chipt$i', t, line: 20, nowrap: true)]),
      ],
    ),
  ],
  'label-badge': [
    _el(
      'row',
      {..._row, ..._between},
      kids: [
        _text('label', _label, line: 20, style: {'display': 'block'}),
        _el('badge', {..._pill, 'flex-shrink': '0'}, kids: [_text('live', 'LIVE', size: 11, line: 16, nowrap: true)]),
      ],
    ),
  ],
  'badge-label': [
    _el(
      'row',
      {..._row, 'column-gap': '12px'},
      kids: [
        _el('badge', _pill, kids: [_text('live', 'LIVE', size: 11, line: 16, nowrap: true)]),
        _text('label', _label, line: 20, style: {'display': 'block'}),
      ],
    ),
  ],
  'two-labels': [
    _el(
      'row',
      {..._row, ..._between},
      kids: [
        _text('label', _label, line: 20, style: {'display': 'block'}),
        _text('other', 'Compared with the same weeks of last year', line: 20, style: {'display': 'block'}),
      ],
    ),
  ],
  'parts': [
    _el(
      'bar',
      {'display': 'flex', 'flex-direction': 'row', 'align-items': 'stretch', 'height': '8px'},
      kids: [
        _el('done', {'width': '30%', 'background-color': 'rgb(20, 120, 60)'}),
        _el('left', {'width': '70%', 'background-color': 'rgb(220, 220, 220)'}),
      ],
    ),
    _text('after', 'Three of ten', line: 20, style: {'display': 'block'}),
  ],
  'whole': [
    _el(
      'row',
      {..._row, 'column-gap': '8px'},
      kids: [
        {
          ..._mark('dot', 20),
          'style': {...(_mark('dot', 20)['style']! as Map<String, String>), 'flex-shrink': '0'},
        },
        _el(
          'field',
          {'width': '100%', 'background-color': 'rgb(240, 240, 240)'},
          kids: [_text('hint', 'Search', line: 20)],
        ),
      ],
    ),
  ],
  'turns': [
    _el(
      'line',
      {..._column, 'row-gap': '12px'},
      wide: const {'flex-direction': 'row', 'align-items': 'center', 'justify-content': 'space-between'},
      kids: [
        _text('label', _label, line: 20, style: {'display': 'block'}),
        _text('when', 'Updated today', size: 12, line: 16, nowrap: true),
      ],
    ),
  ],
  'raised': [
    _el(
      'col',
      {..._column, 'row-gap': '12px'},
      kids: [
        _text('above', 'Above', line: 20, style: {'display': 'block'}),
        _el(
          'lift',
          {'position': 'relative', 'z-index': '10', 'background-color': 'rgb(250, 240, 220)'},
          kids: [
            _text('raised', 'Raised', line: 20, style: {'display': 'block'}),
          ],
        ),
        _text('below', 'Below', line: 20, style: {'display': 'block'}),
      ],
    ),
  ],
  // Grids.
  'thirds': [
    _el(
      'grid',
      {'display': 'grid', 'grid-template-columns': _zeroTrack, 'column-gap': '16px', 'row-gap': '16px'},
      wide: const {'grid-template-columns': 'repeat(3, $_zeroTrack)'},
      kids: [for (var i = 0; i < 6; i++) _card(i)],
    ),
  ],
  'bento': [
    _el(
      'grid',
      {'display': 'grid', 'grid-template-columns': _zeroTrack, 'column-gap': '20px', 'row-gap': '20px'},
      wide: const {'grid-template-columns': 'repeat(12, $_zeroTrack)'},
      kids: [
        _card(1, const {}, const {'grid-column-start': 'span 7', 'grid-column-end': 'span 7'}),
        _card(2, const {}, const {'grid-column-start': 'span 5', 'grid-column-end': 'span 5'}),
      ],
    ),
  ],
  'floors': [
    _el(
      'grid',
      {
        'display': 'grid',
        'align-items': 'center',
        'column-gap': '6px',
        'grid-template-columns': 'minmax(60px, 1.2fr) repeat(2, $_zeroTrack) 40px',
      },
      kids: [
        for (final (i, t) in const ['Rye', '4', '6', 'g'].indexed)
          _text('cell$i', t, line: 20, style: {'display': 'block'}),
      ],
    ),
  ],
  'floor-held': [
    _el(
      'grid',
      {
        'display': 'grid',
        'align-items': 'center',
        'column-gap': '6px',
        'grid-template-columns': 'minmax(200px, 1fr) repeat(2, $_zeroTrack) 40px',
      },
      kids: [
        for (final (i, t) in const ['Rye', '4', '6', 'g'].indexed)
          _text('cell$i', t, line: 20, style: {'display': 'block'}),
      ],
    ),
  ],
  // Words and what stands among them.
  'unmoved': [
    _said('p', _text('bold', '42', size: 16, line: 24, style: {'display': 'inline', 'position': 'relative'})),
  ],
  'moved': [
    _said(
      'p',
      _text('bold', '42', size: 16, line: 24, style: {'display': 'inline', 'position': 'relative', 'top': '-4px'}),
    ),
  ],
  'word-badge': [
    _said(
      'p',
      _text(
        'tag',
        'NEW',
        size: 11,
        line: 14,
        nowrap: true,
        style: {
          'display': 'inline-block',
          'padding-left': '4px',
          'padding-right': '4px',
          'background-color': 'rgb(230, 230, 250)',
        },
      ),
    ),
  ],
  'deep-badge': [
    _said(
      'p',
      _text(
        'tag',
        'NEW',
        size: 11,
        line: 14,
        nowrap: true,
        style: {
          'display': 'inline-block',
          'background-color': 'rgb(230, 230, 250)',
          'padding-left': '4px',
          'padding-right': '4px',
          'padding-top': '8px',
          'padding-bottom': '8px',
        },
      ),
    ),
  ],
  // A picture as wide as it says.
  'glyph-links': [
    _el(
      'nav',
      {..._row, 'column-gap': '12px'},
      kids: [
        for (final (i, t) in const ['Home', 'Orders'].indexed)
          _el(
            'link$i',
            {..._column, 'align-items': 'center', 'row-gap': '2px'},
            kids: [
              {
                ..._el(
                  'svg$i',
                  {'display': 'block', 'width': '16px', 'height': '16px'},
                  tag: 'svg',
                  hover: const {'color': 'rgb(0, 0, 200)'},
                ),
                'svg': _svg,
              },
              _text('linkt$i', t, size: 11, line: 16),
            ],
          ),
      ],
    ),
  ],
  // A line that scrolls, at rest and as a pointer lifts its items.
  'rail-still': [
    _el(
      'port',
      {'overflow-x': 'auto', 'overflow-y': 'hidden'},
      kids: [
        _el(
          'line',
          {'display': 'flex', 'flex-direction': 'row', 'align-items': 'stretch', 'column-gap': '10px'},
          kids: [
            for (var i = 0; i < 6; i++)
              _el(
                'slide$i',
                {'width': '176px', 'flex-shrink': '0', 'background-color': 'rgb(240, 240, 240)'},
                kids: [
                  _text('slidet$i', 'Trail $i', line: 20, style: {'display': 'block'}),
                ],
              ),
          ],
        ),
      ],
    ),
  ],
  // Columns that share out the width by what is in them.
  'figures': _inFace(_table(pad: 0), '400'),
  'rail': [
    _el(
      'port',
      {'overflow-x': 'auto', 'overflow-y': 'hidden'},
      kids: [
        _el(
          'line',
          {'display': 'flex', 'flex-direction': 'row', 'align-items': 'stretch', 'column-gap': '10px'},
          kids: [
            for (var i = 0; i < 6; i++)
              _el(
                'slide$i',
                {
                  'position': 'relative',
                  'width': '176px',
                  'flex-shrink': '0',
                  'background-color': 'rgb(240, 240, 240)',
                },
                hover: {'z-index': '10'},
                kids: [
                  _text('slidet$i', 'Trail $i', line: 20, style: {'display': 'block'}),
                ],
              ),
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
    if (id == 'figures') 'fonts': [_face('Face', _plainFace)],
    if (hovers.isNotEmpty)
      'stateIndex': {
        for (final h in hovers) '$h:hover': [h],
      },
    'root': body,
  }, id: id);
}

String _emitted(String id, [Options options = _plain]) {
  final dir = Directory.systemTemp.createTempSync('h2f_w16_');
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

/// The code of [kids] in a page whose faces are [fonts].
String _set(List<Object> kids, List<Map<String, String>> fonts, {Options options = _plain}) {
  final page = Page.fromJson({
    'viewport': {'width': 390, 'height': 844},
    'fonts': fonts,
    'root': _el('body', {'padding-left': '16px', 'padding-right': '16px'}, tag: 'body', kids: kids),
  }, id: 'w16_set');
  final tokens = Tokens();
  final emitter = Emitter(page, tokens, options: options)..lower();
  emitter.render();
  tokens.frozen = true;
  return emitter.render();
}

Map<String, String> _face(String family, String file, {String weight = '400'}) => {
  'family': family,
  'file': file,
  'weight': weight,
  'style': 'normal',
};

const _made = [
  'FlexLine(',
  'FlexCell(',
  'Tracks(',
  'TrackCell(',
  'LineBox(',
  'InlineFlow(',
  'ShrinkWidth(',
  'ScrollBox(',
  'TableBox(', //
];

/// That each of [ids] is made of stock widgets alone, along and down.
void _expectStock(Iterable<String> ids, {String? holds}) {
  for (final id in ids) {
    for (final made in _made) {
      expect(_code(id), isNot(contains(made)), reason: id);
    }
    if (holds != null) expect(_code(id), contains(holds), reason: id);
  }
}

void main() {
  tearDownAll(() => _tmp.deleteSync(recursive: true));

  test('every lowering keeps the invariants, at rest and in its states', () {
    for (final id in _layouts.keys) {
      final dir = Directory.systemTemp.createTempSync('h2f_w16_');
      try {
        expect(verifyEmitterInvariants(emitPages([_page(id)], dir.path, _plain)), isEmpty, reason: id);
      } finally {
        dir.deleteSync(recursive: true);
      }
    }
  });

  group('a label of one line', () {
    test('needs no LineBox in a pill no line of text stands on', () {
      _expectStock(const ['pill-link'], holds: 'Column(');
    });

    test('needs none where it is cut at its edge', () {
      _expectStock(const ['cut-label'], holds: 'Flexible(child: Text(');
      expect(_code('cut-label'), contains('overflow: .ellipsis'));
    });

    test('needs none for a strut, which names its bundled face once', () {
      final code = _set(
        [
          _el(
            'row',
            _row,
            kids: [
              {
                ..._text('star', '★ Top', line: 19.25, nowrap: true),
                'text': {
                  'font-family': 'Latin, Stars',
                  'font-size': '14px',
                  'line-height': '19.25px',
                  'white-space': 'nowrap', //
                  'color': 'rgb(20, 20, 20)',
                },
              },
            ],
          ),
        ],
        [
          _face('Latin', _font('Latin.ttf', [_ascii])),
          _face('Stars', _font('Stars.ttf', [(0x2605, 0x2605)])),
        ],
        options: const Options(plain: true, package: 'my_pkg'),
      );
      expect(code, contains('Top'));
      expect(code, isNot(contains('LineBox(')));
      expect(code, isNot(contains('packages/my_pkg/packages/')));
      // Text.build puts the package before a strut's family a second time.
      expect(code, isNot(matches(RegExp(r"StrutStyle\([^)]*package: 'my_pkg'"))));
    });
  });

  group('a line of items', () {
    test('of a least width that fits them is a Wrap', () => _expectStock(const ['fit-chips'], holds: 'Wrap('));

    test('of a badge and a label gives the label alone the rest', () {
      _expectStock(const ['label-badge', 'badge-label'], holds: 'Row(');
      for (final id in const ['label-badge', 'badge-label']) {
        expect('Flexible('.allMatches(_code(id)), hasLength(1), reason: id);
        expect(_code(id), isNot(contains('flex:')), reason: id);
      }
    });

    test('that share what it is short of stays a FlexLine', () {
      expect(_code('two-labels'), contains('FlexLine('));
      expect(_code('two-labels'), isNot(contains('Flexible(')));
    });

    test('that are parts of the whole of it are Expanded by their shares', () {
      _expectStock(const ['parts'], holds: 'Expanded(flex: 3');
      expect(_code('parts'), contains('Expanded(flex: 7'));
    });

    test('has an item as wide as the line in what the others leave', () {
      _expectStock(const ['whole'], holds: 'Expanded(');
    });

    test('is a Flex of either direction where the bands turn it', () {
      _expectStock(const ['turns'], holds: 'Flex(direction: (width >= 640 ? .horizontal : .vertical)');
    });

    test('is a Column round an item raised over nothing', () => _expectStock(const ['raised'], holds: 'Column('));
  });

  group('a grid', () {
    test('of one column, or of three alike, is a Column or Rows', () {
      _expectStock(const ['thirds'], holds: 'IntrinsicHeight(child: Row(');
    });

    test('of wide cells has each cell its part of the gaps', () {
      _expectStock(const ['bento'], holds: '(width >= 640 ? IntrinsicHeight(child: Row(');
      // 7 and 5 of 12 columns 20 apart: each of the 12 has 11 / 12 of a gap.
      expect(_code('bento'), contains('Expanded(flex: 7, child: Container(margin: const .only(right: 8.3333)'));
      expect(_code('bento'), contains('Expanded(flex: 5, child: Container(margin: const .only(left: 11.6667)'));
    });

    test('of columns wider than their floors is a Row, and stays Tracks where one is not', () {
      _expectStock(const ['floors'], holds: 'Expanded(flex: 6');
      expect(_code('floor-held'), contains('Tracks('));
    });
  });

  group('a table as wide as its room', () {
    final bold = _font('Bold.ttf', [_ascii], wght: (100, 400, 900));

    test('is a Table whose columns grow by what is in them', () {
      final code = _set(_inFace(_table(), '400'), [_face('Face', _plainFace)]);
      expect(code, isNot(contains('TableBox(')));
      // Each character is 7px wide, in 16px of padding.
      for (final (c, w) in const [(0, 79), (1, 51), (2, 44)]) {
        expect(code, contains('$c: IntrinsicColumnWidth(flex: $w)'));
      }
    });

    test('stays a TableBox where the width of its text is not known', () {
      expect(_set(_inFace(_table(), '700'), [_face('Face', bold, weight: '100 900')]), contains('TableBox('));
      expect(_set(_inFace(_table(), '400'), const []), contains('TableBox('));
    });

    test('stays a TableBox under a least width its text runs past', () {
      final table = _table(longest: 'A flour of rye milled whole and sifted once');
      final wide = {
        ...table,
        'style': {...table['style']! as Map<String, String>, 'min-width': '300px'},
      };
      expect(_set(_inFace(wide, '400'), [_face('Face', _plainFace)]), contains('TableBox('));
    });
  });

  group('words and what stands among them', () {
    test('are one Text where a relative one does not move', () {
      _expectStock(const ['unmoved'], holds: "Text('Orders sent 42 today reach");
      expect(_code('moved'), contains('InlineBox(offset: Offset(0, -4'));
    });

    test('have a badge as a WidgetSpan where it is no deeper than the line', () {
      _expectStock(const ['word-badge'], holds: 'WidgetSpan(');
      expect(_code('deep-badge'), contains('InlineAtom('));
    });
  });

  test('columns of a table are drawn as wide as CSS has them', () {
    _expectStock(const ['figures'], holds: 'IntrinsicColumnWidth(flex: 63)');
  });

  test('a picture is as wide as it says with nothing to shrink it', () {
    _expectStock(const ['glyph-links'], holds: 'SvgPicture.string(');
  });

  test('a line that scrolls is in one stock scroller, at rest and lifted', () {
    _expectStock(const ['rail-still'], holds: 'SingleChildScrollView(scrollDirection: .horizontal');
    expect(_code('rail-still'), isNot(contains('OverflowBox(')));
    expect(_code('rail'), isNot(contains('ScrollBox(')));
    expect(_code('rail'), contains('SingleChildScrollView(scrollDirection: .horizontal'));
  });

  test('the page starts from the style the fewest others have to take back', () {
    final code = _set([
      // One style, said eight times: bold figures of one width.
      for (var i = 0; i < 8; i++)
        {
          ..._text('figure$i', '1$i', line: 20, style: {'display': 'block'}),
          'text': {
            'font-family': 'Arial', 'font-size': '14px', 'line-height': '20px', 'color': 'rgb(20, 20, 20)', //
            'font-weight': '700', 'font-variant-numeric': 'tabular-nums',
          },
        },
      for (final size in const [11, 12, 13, 15, 16, 18, 20, 24])
        _text('said$size', 'Said $size', size: size, style: {'display': 'block'}),
    ], const []);
    final base = code.substring(
      code.indexOf('DefaultTextStyle('),
      code.indexOf('child:', code.indexOf('DefaultTextStyle(')),
    );
    expect(base, isNot(contains('fontWeight')));
    expect(base, isNot(contains('fontFeatures')));
    expect(code, isNot(contains('.w400')));
    expect(code, contains('.w700'));
  });

  test('a page of few styles starts from the one most of its texts have', () {
    final code = _set([
      for (var i = 0; i < 3; i++) _text('said$i', 'Said $i', size: 13, style: {'display': 'block'}),
      _text('head', 'Head', size: 24, style: {'display': 'block'}),
      _text('foot', 'Foot', size: 11, style: {'display': 'block'}),
    ], const []);
    expect(code, contains("Text('Said 0'),"));
  });

  test('nothing overflows, larger text or not, and the page is laid out as CSS has it', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave16_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    Future<Map<String, dynamic>> draw(String name, Options options) async {
      final dir = '${tmp.path}/$name';
      writePackage([for (final id in _layouts.keys) _page(id)], dir, name: name, options: options);
      File('$dir/test/wave16_test.dart').writeAsStringSync('''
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
      ${[for (final (w, s) in _larger) '($w, $s)'].join(', ')},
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
      final run = await Process.run(_flutter, ['test', '--no-pub', 'test/wave16_test.dart'], workingDirectory: dir);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      return jsonDecode(File('$dir/drawn.json').readAsStringSync()) as Map<String, dynamic>;
    }

    final stock = await draw('wave16_stock', _plain);
    final css = await draw('wave16_css', _reference);
    expect(stock, hasLength(_layouts.length * (_widths.length + _larger.length)));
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
