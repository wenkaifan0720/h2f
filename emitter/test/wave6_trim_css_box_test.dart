/// Wave 6: css_box widgets are written only where CSS needs them. Each group
/// checks a stock Flutter lowering beside the cases that must keep css_box.
library;

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

const _plain = Options(plain: true, states: true);
const _reference = Options(plain: true, states: true, referenceOnly: true);

Map<String, Object?> _el(
  String id,
  Map<String, String> style, {
  String tag = 'div',
  List<Object> kids = const [],
  List<Map<String, Object?>>? ranges,
  String? svg,
}) => {
  'id': id,
  'tag': tag,
  'style': {'display': 'block', ...style},
  'ranges': ?ranges,
  'svg': ?svg,
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

Map<String, Object?> _text(String id, String text, {double size = 14, Map<String, String> style = const {}}) => {
  'id': id,
  'tag': 'span',
  'style': {'display': 'block', ...style},
  'text': {
    'font-size': '${size}px',
    'line-height': '20px',
    'color': 'rgb(20, 20, 20)',
    'text-align': ?style['text-align'],
  },
  'children': [
    {'text': text},
  ],
};

Map<String, Object?> _icon(String id, {double size = 16}) =>
    _el(id, {'width': '${size}px', 'height': '${size}px', 'flex-shrink': '0', 'background-color': 'rgb(200, 40, 40)'});

Map<String, Object?> _picture(String id, {Map<String, String> style = const {}}) => _el(
  id,
  {'width': '100%', 'aspect-ratio': '2 / 1', ...style},
  tag: 'svg',
  svg: '<svg viewBox="0 0 200 100" xmlns="http://www.w3.org/2000/svg"><rect width="200" height="100"/></svg>',
);

/// [kids] on a scrolling page, as wide as the window less nothing.
String _emit(List<Object> kids, {Options options = _plain, int width = 390, Map<String, String> body = const {}}) {
  final page = Page.fromJson({
    'viewport': {'width': width, 'height': 844},
    'root': _el('body', body, tag: 'body', kids: kids),
  }, id: 'w6');
  return (Emitter(page, Tokens(), options: options)..lower()).render();
}

int _count(String code, String widget) => RegExp('\\b$widget\\(').allMatches(code).length;

final _flexBox = RegExp(r'\b(FlexLine|FlexCell|AutoEdges)\(');

const _row = {'display': 'flex', 'flex-direction': 'row'};
const _column = {'display': 'flex', 'flex-direction': 'column'};
const _wide = 'Quarterly revenue report for the whole northern sales region and its partners';

void main() {
  group('auto margins', () {
    List<Object> card(Map<String, String> style, {Map<String, String> last = const {}}) => [
      _el(
        'card',
        {..._column, 'row-gap': '8px', ...style},
        kids: [
          _text('title', 'Starter'),
          _text('price', '19'),
          _el('cta', {'margin-top': 'auto', 'height': '40px', 'background-color': 'rgb(0, 0, 0)', ...last}),
        ],
      ),
    ];

    test('margin-top: auto in a column of a stated height is a Spacer', () {
      final code = _emit(card({'height': '320px'}));
      expect(code, contains('Spacer()'));
      expect(code, contains('Column('));
      expect(code, isNot(contains(_flexBox)));
    });

    test('margin-top: auto in a card stretched to its row is a Spacer in an IntrinsicHeight', () {
      final code = _emit([
        _el(
          'grid',
          {'display': 'grid', 'grid-template-columns': 'minmax(0, 1fr) minmax(0, 1fr)', 'column-gap': '12px'},
          kids: [
            ...card(const {}),
            _el('tall', {'height': '300px', 'background-color': 'rgb(9, 9, 9)'}),
          ],
        ),
      ]);
      expect(code, contains('Spacer()'));
      expect(code, contains('IntrinsicHeight('));
      expect(code, isNot(contains('AutoEdges(')));
    });

    test('margin-top: auto with no height to share gives no Spacer', () {
      final code = _emit(card(const {}));
      expect(code, isNot(contains('Spacer()')));
      expect(code, isNot(contains('Expanded(')));
    });

    test('a side margin beside the auto one stays a Padding', () {
      final code = _emit(card({'height': '320px'}, last: {'margin-left': '12px', 'margin-right': '12px'}));
      expect(code, contains('Spacer()'));
      expect(code, contains('margin: const .symmetric(horizontal: 12)'));
    });

    test('margin-left: auto in a row of a known width takes the free room', () {
      final code = _emit([
        _el(
          'nav',
          {..._row, 'width': '360px', 'align-items': 'center'},
          kids: [
            _icon('logo'),
            _el('end', {'margin-left': 'auto', 'width': '40px', 'height': '20px', 'background-color': 'rgb(0, 0, 0)'}),
          ],
        ),
      ]);
      expect(code, contains('Spacer()'));
      expect(code, isNot(contains(_flexBox)));
    });

    test('auto margins on both sides are a Spacer on each', () {
      final code = _emit([
        _el(
          'nav',
          {..._row, 'width': '360px', 'align-items': 'center'},
          kids: [
            _icon('a'),
            _el('mid', {
              'margin-left': 'auto',
              'margin-right': 'auto',
              'width': '40px',
              'height': '20px',
              'background-color': 'rgb(0, 0, 0)',
            }),
            _icon('b'),
          ],
        ),
      ]);
      expect(_count(code, 'Spacer'), 2);
      expect(code, isNot(contains(_flexBox)));
    });

    test('margin-left: auto in a row as wide as its content gives no Spacer', () {
      final code = _emit([
        _el(
          'host',
          {'position': 'relative', 'height': '80px'},
          kids: [
            _el(
              'pill',
              {..._row, 'position': 'absolute', 'left': '0px', 'top': '0px', 'align-items': 'center'},
              kids: [
                _icon('a'),
                _el('b', {
                  'margin-left': 'auto',
                  'width': '40px',
                  'height': '20px',
                  'background-color': 'rgb(0, 0, 0)',
                }),
              ],
            ),
          ],
        ),
      ]);
      expect(code, isNot(contains('Spacer()')));
      expect(code, isNot(contains('Expanded(')));
    });

    test('an auto margin of one band alone keeps one column for every band', () {
      final code = _emit([
        _el(
          'card',
          {..._column, 'height': '320px'},
          kids: [
            _text('title', 'Starter'),
            _el(
              'cta',
              {'margin-top': 'auto', 'height': '40px', 'background-color': 'rgb(0, 0, 0)'},
              ranges: [
                {
                  'min': 0,
                  'max': 767,
                  'style': {'margin-top': '8px'},
                },
              ],
            ),
          ],
        ),
      ], width: 1280);
      expect(code, isNot(contains(_flexBox)));
      expect(_count(code, 'Column'), 1);
      expect(RegExp("'Starter'").allMatches(code).length, 1);
      expect(code, contains('Spacer()'));
    });

    test('the reference lowering keeps AutoEdges', () {
      final code = _emit(card({'height': '320px'}), options: _reference);
      expect(code, contains('AutoEdges('));
      expect(code, isNot(contains('Spacer()')));
    });
  });

  group('rows and columns', () {
    test('a pill as wide as its content is a Row', () {
      final code = _emit([
        _el(
          'host',
          {..._row, 'width': '360px', 'justify-content': 'center'},
          kids: [
            _el(
              'pill',
              {
                ..._row,
                'align-items': 'center',
                'column-gap': '6px',
                'padding-left': '12px',
                'padding-right': '12px',
                'background-color': 'rgb(230, 230, 230)',
              },
              kids: [_text('label', 'Annual'), _text('save', '20%', size: 12)],
            ),
          ],
        ),
      ]);
      expect(code, isNot(contains(_flexBox)));
      expect(code, contains('mainAxisSize: .min'));
    });

    test('a column with margins and boxes of stated sizes is a Column', () {
      final code = _emit([
        _el(
          'col',
          {..._column, 'row-gap': '12px'},
          kids: [
            _text('title', 'Overview', style: {'margin-bottom': '6px'}),
            _icon('dot', size: 24),
            _text('body', _wide),
          ],
        ),
      ]);
      expect(code, isNot(contains(_flexBox)));
      expect(code, contains('spacing: 12'));
      expect(code, contains('width: 24'));
    });

    test('the one text of a row that can wrap is Flexible', () {
      final code = _emit([
        _el(
          'line',
          {..._row, 'align-items': 'center', 'column-gap': '10px'},
          kids: [_icon('dot'), _text('label', _wide)],
        ),
      ]);
      expect(code, isNot(contains(_flexBox)));
      expect(code, contains('Flexible('));
    });

    test('shares of a row that add up to its width are Expanded', () {
      final code = _emit([
        _el(
          'bars',
          {..._row, 'height': '8px', 'column-gap': '4px'},
          kids: [
            _el('a', {'width': '60%', 'background-color': 'rgb(1, 1, 1)'}),
            _el('b', {'width': '40%', 'background-color': 'rgb(2, 2, 2)'}),
          ],
        ),
      ]);
      expect(code, isNot(contains(_flexBox)));
      expect(code, contains('flex: 3'));
      expect(code, contains('flex: 2'));
    });

    List<Object> boxes(List<int> widths, {String shrink = '1'}) => [
      _el(
        'line',
        {..._row, 'column-gap': '12px'},
        kids: [
          for (final (i, w) in widths.indexed)
            _el('b$i', {
              'width': '${w}px',
              'height': '40px',
              'flex-shrink': shrink,
              'background-color': 'rgb(0, 0, 0)',
            }),
        ],
      ),
    ];

    test('equal boxes wider than the window each give up the same share', () {
      final code = _emit(boxes(const [140, 140, 140]));
      expect(_count(code, 'Flexible'), 3);
      expect(code, isNot(contains(_flexBox)));
    });

    test('unequal boxes wider than the window keep the FlexLine', () {
      expect(_emit(boxes(const [200, 140, 120])), contains('FlexLine('));
    });

    test('rigid boxes wider than the window never overflow a Row', () {
      final code = _emit(boxes(const [140, 140, 140], shrink: '0'));
      expect(code, contains(RegExp(r'\b(FlexLine|OverflowBox)\(')));
    });

    test('two texts that shrink in proportion keep the FlexLine', () {
      final code = _emit([
        _el('line', {..._row, 'column-gap': '12px'}, kids: [_text('a', _wide), _text('b', '$_wide, by quarter')]),
      ]);
      expect(code, contains('FlexLine('));
    });

    test('an icon that would shrink with a wrapping label keeps the FlexLine', () {
      final code = _emit([
        _el(
          'bar',
          {..._row, 'width': '200px', 'column-gap': '8px', 'align-items': 'center'},
          kids: [
            _text('title', 'October agenda', size: 20),
            _el(
              'brand',
              {..._row, 'margin-left': 'auto', 'align-items': 'center', 'column-gap': '8px'},
              kids: [
                _el(
                  'mark',
                  const {},
                  tag: 'svg',
                  svg:
                      '<svg width="32" height="32" viewBox="0 0 32 32" xmlns="http://www.w3.org/2000/svg">'
                      '<rect width="32" height="32"/></svg>',
                ),
                _text('name', 'New event', size: 20),
              ],
            ),
          ],
        ),
      ]);
      expect(code, contains('FlexLine('));
    });

    test('the reference lowering keeps FlexLine and FlexCell', () {
      final code = _emit([
        _el(
          'line',
          {..._row, 'align-items': 'center', 'column-gap': '10px'},
          kids: [_icon('dot'), _text('label', _wide)],
        ),
      ], options: _reference);
      expect(code, contains('FlexLine('));
      expect(code, contains('FlexCell('));
    });
  });

  group('wrapping rows', () {
    List<Object> chips(Map<String, String> style, {Map<String, String> chip = const {}}) => [
      _el(
        'chips',
        {..._row, 'flex-wrap': 'wrap', 'column-gap': '8px', 'row-gap': '6px', 'align-items': 'center', ...style},
        kids: [
          for (var i = 0; i < 6; i++)
            _el('c$i', {'width': '90px', 'height': '${24 + i}px', 'background-color': 'rgb(0, 0, 0)', ...chip}),
        ],
      ),
    ];

    test('chips that do not stretch are a Wrap', () {
      final code = _emit(chips(const {}));
      expect(code, contains('Wrap('));
      expect(code, contains('spacing: 8'));
      expect(code, contains('runSpacing: 6'));
      expect(code, contains('crossAxisAlignment: .center'));
      expect(code, isNot(contains(_flexBox)));
    });

    for (final (css, dart) in const [
      ('center', '.center'),
      ('flex-end', '.end'),
      ('space-between', '.spaceBetween'),
      ('space-around', '.spaceAround'),
      ('space-evenly', '.spaceEvenly'),
    ]) {
      test('justify-content: $css is WrapAlignment$dart', () {
        final code = _emit(chips({'justify-content': css}));
        expect(code, contains('Wrap('));
        expect(code, contains(RegExp('[^s]alignment: ${RegExp.escape(dart)}')));
      });
    }

    test('a full-width item of a Wrap takes a line of its own', () {
      final code = _emit([
        _el(
          'chips',
          {..._row, 'flex-wrap': 'wrap', 'column-gap': '8px', 'row-gap': '6px', 'align-items': 'center'},
          kids: [
            _icon('a'),
            _el('rule', {'width': '100%', 'height': '1px', 'background-color': 'rgb(0, 0, 0)'}),
            _icon('b'),
          ],
        ),
      ]);
      expect(code, contains('Wrap('));
      expect(code, contains('double.infinity'));
      expect(code, isNot(contains(_flexBox)));
    });

    test('wrap-reverse, growing items and auto margins keep the FlexLine', () {
      for (final (style, chip) in const [
        ({'flex-wrap': 'wrap-reverse'}, <String, String>{}),
        (<String, String>{}, {'flex-grow': '1'}),
        (<String, String>{}, {'margin-left': 'auto'}),
      ]) {
        final code = _emit(chips(style, chip: chip));
        expect(code, contains('FlexLine('), reason: '$style $chip');
        expect(code, isNot(contains(RegExp(r'\bWrap\('))), reason: '$style $chip');
      }
    });

    test('the reference lowering keeps the FlexLine', () {
      expect(_emit(chips(const {}), options: _reference), contains('FlexLine('));
    });
  });

  group('pictures', () {
    test('a full-width picture in a stretched column is an AspectRatio alone', () {
      final code = _emit([
        _el('col', _column, kids: [_picture('art'), _text('cap', 'Figure 1')]),
      ]);
      expect(code, contains('AspectRatio('));
      expect(code, isNot(contains('RatioBox(')));
      expect(code, isNot(contains('Compressible(')));
    });

    test('a picture in an auto track answers for its width round an AspectRatio', () {
      final code = _emit([
        _el(
          'grid',
          {'display': 'grid', 'grid-template-columns': 'auto 1fr', 'column-gap': '12px'},
          kids: [
            _el('a', const {}, kids: [_picture('art'), _text('cap', 'Figure 1')]),
            _el('b', const {}, kids: [_text('body', _wide)]),
          ],
        ),
      ]);
      expect(code, contains('Compressible('));
      expect(code, contains('AspectRatio('));
      expect(code, isNot(contains('RatioBox(')));
    });

    test('a full-width picture on a line of a block needs no FractionalWidth', () {
      final code = _emit([
        _el(
          'tile',
          {'width': '128px'},
          kids: [
            _picture('art', style: {'display': 'inline'}),
            'VOL. 02',
          ],
        ),
      ]);
      expect(code, contains('InlineAtom('));
      expect(code, contains('AspectRatio('));
      expect(code, isNot(contains('FractionalWidth(')));
      expect(code, isNot(contains('Compressible(')));
    });

    test('a half-width picture on a line keeps its FractionalWidth', () {
      final code = _emit([
        _el(
          'tile',
          {'width': '128px'},
          kids: [
            _picture('art', style: {'display': 'inline', 'width': '50%'}),
            'VOL. 02',
          ],
        ),
      ]);
      expect(code, contains('FractionalWidth('));
    });

    test('a ratio box with text in it keeps its RatioBox', () {
      final code = _emit([
        _el('card', {'aspect-ratio': '2 / 1', 'background-color': 'rgb(230, 230, 230)'}, kids: [_text('body', _wide)]),
      ]);
      expect(code, contains('RatioBox('));
      expect(code, isNot(contains('AspectRatio(')));
    });

    test('the reference lowering keeps RatioBox and Compressible', () {
      final code = _emit([
        _el('col', _column, kids: [_picture('art'), _text('cap', 'Figure 1')]),
      ], options: _reference);
      expect(code, contains('RatioBox('));
      expect(code, contains('Compressible('));
    });
  });

  group('shrink-to-fit', () {
    List<Object> person(List<Object> lines, {Map<String, String> track = const {}}) => [
      _el(
        'grid',
        {'display': 'grid', 'grid-template-columns': '1fr', ...track},
        kids: [
          _el(
            'row',
            {..._row, 'column-gap': '12px'},
            kids: [
              _icon('face', size: 40),
              _el('who', const {}, kids: lines),
            ],
          ),
        ],
      ),
    ];

    test('a shrinking column of texts is a Column that stretches nothing', () {
      final code = _emit(person([_text('name', _wide), _text('role', 'Owner')]));
      expect(code, contains('Flexible('));
      expect(code, contains('crossAxisAlignment: .start'));
      expect(code, isNot(contains('ShrinkWidth(')));
      expect(code, isNot(contains('IntrinsicWidth(')));
    });

    test('a shrinking column with a painted box still stretches in a ShrinkWidth', () {
      final code = _emit(
        person([
          _text('name', _wide),
          _el('bar', {'height': '4px', 'background-color': 'rgb(0, 0, 0)'}),
        ]),
      );
      expect(code, contains('crossAxisAlignment: .stretch'));
      expect(code, contains('ShrinkWidth('));
    });

    test('a shrinking column of centred texts is a Column that centres them', () {
      final code = _emit(
        person([
          _text('name', _wide, style: {'text-align': 'center'}),
          _text('role', 'Owner', style: {'text-align': 'center'}),
        ]),
      );
      expect(code, matches(RegExp(r'Flexible\(child: Column\(children: \[Text\(')));
      expect(code, isNot(contains('ShrinkWidth(')));
    });

    test('the reference lowering keeps the FlexLine', () {
      final code = _emit(person([_text('name', _wide), _text('role', 'Owner')]), options: _reference);
      expect(code, contains('FlexLine('));
    });
  });

  group('percentage padding', () {
    test('keeps the Inset that resolves it', () {
      final code = _emit([
        _el('box', {'padding-left': '10%'}, kids: [_text('body', 'Hello')]),
      ]);
      expect(code, contains('Inset('));
    });
  });

  group('scrollers', () {
    List<Object> panel(Map<String, String> style, {Map<String, String> first = const {}}) => [
      _el(
        'shell',
        {..._column, 'height': '400px'},
        kids: [
          _el(
            'list',
            {'flex-grow': '1', 'flex-basis': '0px', 'min-height': '0px', 'overflow-y': 'auto', ...style},
            kids: [
              _text('head', 'Inbox', style: first),
              for (var i = 0; i < 4; i++) _el('r$i', {'height': '120px', 'background-color': 'rgb(0, 0, 0)'}),
            ],
          ),
        ],
      ),
    ];

    test('a list that scrolls down is a SingleChildScrollView', () {
      final code = _emit(panel(const {}));
      expect(code, isNot(contains('ScrollBox(')));
      expect(_count(code, 'SingleChildScrollView'), 2, reason: 'the page and the list');
    });

    test('a list with a sticky heading keeps its ScrollBox', () {
      final code = _emit(panel(const {}, first: {'position': 'sticky', 'top': '0px'}));
      expect(code, contains('ScrollBox('));
    });

    test('a box that scrolls both ways at no stated height keeps its ScrollBox', () {
      final code = _emit(panel({'overflow-x': 'auto'}));
      expect(code, contains('ScrollBox('));
    });

    test('the reference lowering keeps its ScrollBox', () {
      expect(_emit(panel(const {}), options: _reference), contains('ScrollBox('));
    });
  });

  // Layouts where a stock widget and CSS part ways: each was drawn wrong by a
  // lowering that did not check for it.
  group('where stock widgets and CSS differ', () {
    Map<String, Object?> box(
      String id,
      Map<String, String> style, {
      List<Object> kids = const [],
      String tag = 'div',
      String? svg,
    }) => _el(id, {'background-color': 'rgb(9, 9, 9)', ...style}, kids: kids, tag: tag);

    const square = {'width': '40px', 'height': '40px', 'flex-shrink': '0'};

    Map<String, Object?> pill(String id, {String label = 'Order history', Map<String, String> style = const {}}) => _el(
      id,
      {..._row, 'align-items': 'center', 'column-gap': '8px', ...style},
      kids: [
        box('$id-dot', const {'width': '8px', 'height': '8px', 'flex-shrink': '0'}),
        _text('$id-label', label),
      ],
    );

    test('a button stretched past its lines keeps them in the middle', () {
      List<Object> row(String tag) => [
        _el(
          'row',
          {..._row, 'width': '360px', 'column-gap': '12px'},
          kids: [
            box(
              'item',
              const {'display': 'inline-block', 'padding-left': '8px', 'padding-right': '8px'},
              tag: tag,
              kids: [_text('a', 'Starter plan'), _text('b', 'For small teams')],
            ),
            box('tall', const {'width': '96px', 'height': '120px', 'flex-shrink': '0'}),
          ],
        ),
      ];
      expect(_emit(row('button')), contains('mainAxisAlignment: .center'));
      expect(_emit(row('div')), isNot(contains('mainAxisAlignment: .center')));
    });

    test('a rigid cell of a Row has no Flexible in it', () {
      final code = _emit([
        _el(
          'row',
          {..._row, 'column-gap': '12px'},
          kids: [
            pill('pill', label: _wide, style: const {'flex-shrink': '0'}),
            _text('plan', 'Pro'),
          ],
        ),
      ]);
      expect(code, isNot(contains('Flexible(')), reason: 'its width has no end, and a Row throws');
    });

    test('a pill in a column that gives up width can give it up too', () {
      final code = _emit([
        _el(
          'row',
          {..._row, 'column-gap': '8px'},
          kids: [
            _el('col', _column, kids: [pill('pill')]),
            _text('w', _wide),
          ],
        ),
      ]);
      expect(code, contains('FlexCell('), reason: 'a rigid Row would overflow');
    });

    group('items drawn back over the one before', () {
      List<Object> avatars(Map<String, String> style, {List<Object> more = const []}) => [
        _el(
          'row',
          {..._row, 'width': '360px', 'column-gap': '16px', ...style},
          kids: [
            for (var i = 0; i < 3; i++) box('a$i', {...square, if (i > 0) 'margin-left': '-12px'}),
            ...more,
          ],
        ),
      ];

      test('stand in a Row that puts the gaps in itself', () {
        final code = _emit(avatars(const {}));
        expect(code, isNot(contains(_flexBox)));
        expect(_count(code, 'SizedBox'), greaterThanOrEqualTo(2));
      });

      test('keep the FlexLine where free room goes between the items', () {
        for (final justify in const ['space-between', 'space-around', 'space-evenly']) {
          final code = _emit(avatars({'justify-content': justify}));
          expect(code, contains('FlexLine('), reason: justify);
          expect(code, isNot(contains('SizedBox(width: 4)')), reason: justify);
        }
      });

      test('keep the FlexLine from right to left', () {
        expect(_emit(avatars(const {'direction': 'rtl'})), contains('FlexLine('));
      });

      test('keep the FlexLine beside an auto margin', () {
        final code = _emit(
          avatars(
            const {'align-items': 'center'},
            more: [
              _text('t', _wide),
              box('end', const {...square, 'margin-left': 'auto'}),
            ],
          ),
        );
        expect(code, contains('AutoEdges('));
      });
    });

    group('shares of a row', () {
      List<Object> shares(Map<String, String> first, Map<String, String> second) => [
        _el(
          'row',
          {..._row, 'column-gap': '16px', 'height': '40px'},
          kids: [
            box('a', {'width': '50%', 'box-sizing': 'border-box', ...first}),
            box('b', {'width': '50%', 'box-sizing': 'border-box', ...second}),
          ],
        ),
      ];
      const padded = {'padding-left': '24px', 'padding-right': '24px'};

      test('padded alike are Expanded', () {
        final code = _emit(shares(padded, padded));
        expect(code, contains('Expanded('));
        expect(code, isNot(contains(_flexBox)));
      });

      test('padded unlike shrink by what is inside the padding', () {
        expect(_emit(shares(padded, const {})), contains('FlexLine('));
      });
    });

    test('a text rigid in the wide band is no Flexible there', () {
      final code = _emit(width: 1280, [
        _el(
          'row',
          {..._row, 'width': '300px', 'column-gap': '12px', 'align-items': 'center'},
          kids: [
            _icon('i'),
            {
              ..._text('t', _wide, style: const {'flex-shrink': '0'}),
              'ranges': [
                {
                  'min': 0,
                  'max': 767,
                  'style': {'flex-shrink': '1'},
                },
              ],
            },
          ],
        ),
      ]);
      final flat = code.replaceAll(RegExp(r'\s+'), ' ');
      final wide = flat.split('context.w >= 768 ? ').last.split(' : Row(').first;
      expect(wide, contains('OverflowBox('));
      expect(wide, isNot(contains('Flexible(')));
      expect(flat, contains('Flexible('), reason: 'the narrow band wraps it');
    });

    test('the least width of a sibling takes room from a row', () {
      final code = _emit([
        _el(
          'row',
          {..._row, 'column-gap': '8px'},
          kids: [
            _el(
              'pill',
              {..._row, 'align-items': 'center', 'column-gap': '8px'},
              kids: [
                box('dot', const {'width': '8px', 'height': '8px'}),
                _text('label', 'Order history'),
              ],
            ),
            _text('w', 'Pro plan', style: const {'min-width': '330px'}),
          ],
        ),
      ]);
      expect(_count(code, 'FlexLine'), 2, reason: 'the dot shrinks with the label');
      expect(code, isNot(contains('Flexible(')));
    });

    group('a text beside an item pushed to the end', () {
      String person(int width, {Map<String, String> name = const {}}) => _emit([
        _el(
          'row',
          {..._row, 'width': '${width}px', 'column-gap': '16px', 'align-items': 'center'},
          kids: [
            box('avatar', const {'width': '56px', 'height': '56px', 'flex-shrink': '0'}),
            _text('name', 'Reorganization lead', style: name),
            box('follow', const {'width': '76px', 'height': '32px', 'flex-shrink': '0', 'margin-left': 'auto'}),
          ],
        ),
      ]);

      test('is a Row where its longest word fits', () {
        final code = person(360);
        expect(code, contains('Flexible('));
        expect(code, isNot(contains(_flexBox)));
      });

      test('keeps the FlexLine where the word would be broken', () {
        expect(person(220), contains('AutoEdges('));
      });

      test('is a Row in any room where it is cut at its edge', () {
        const cut = {'overflow-x': 'hidden', 'overflow-y': 'hidden', 'text-overflow': 'ellipsis', 'min-width': '0px'};
        expect(person(220, name: cut), isNot(contains('AutoEdges(')));
      });
    });

    test('a row whose depth is asked for at a greater width keeps the FlexLine', () {
      // A box of a stated width in a stretched line answers for its texts at
      // the width of the line: too few lines, which a Column would report.
      final code = _emit(width: 1280, [
        _el(
          'grid',
          const {'display': 'grid', 'grid-template-columns': 'minmax(0, 1fr) minmax(0, 1fr)', 'column-gap': '12px'},
          kids: [
            _el(
              'side',
              {..._row, 'align-items': 'flex-start', 'width': '240px'},
              kids: [
                _el(
                  'line',
                  {..._row, 'align-items': 'center', 'justify-content': 'flex-end', 'padding-left': '12px'},
                  kids: [
                    _el(
                      'col',
                      {..._column, 'align-items': 'flex-start'},
                      kids: [_text('a', 'Order history'), _text('b', 'Riley Chen'), _text('c', _wide)],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ]);
      expect(code, contains('FlexLine('));
    });

    group('a full width with margins at the sides', () {
      const sides = {'margin-left': '8px', 'margin-right': '8px'};

      List<Object> chips(Map<String, String> style) => [
        _el(
          'row',
          {..._row, 'flex-wrap': 'wrap', 'align-items': 'flex-start', 'column-gap': '8px'},
          kids: [
            _text('a', 'Pro'),
            _el('b', {'width': '100%', ...style}, kids: [_text('c', 'Line')]),
          ],
        ),
      ];

      test('stands out of a wrapping row, so keeps the FlexLine', () {
        expect(_emit(chips(const {})), contains('Wrap('));
        expect(_emit(chips(sides)), contains('FlexLine('));
      });

      test('stands out of a line of text, so keeps the FractionalWidth', () {
        List<Object> line(Map<String, String> style) => [
          _el(
            'p',
            const {},
            kids: [
              'Look at ',
              _picture('pic', style: {'display': 'inline', ...style}),
              ' this',
            ],
          ),
        ];
        expect(_emit(line(const {})), isNot(contains('FractionalWidth(')));
        expect(_emit(line(sides)), contains('FractionalWidth('));
      });
    });

    test('a full-width line beside items that stretch keeps the FlexLine', () {
      final code = _emit([
        _el(
          'row',
          {..._row, 'flex-wrap': 'wrap', 'column-gap': '8px'},
          kids: [
            box('x', const {'width': '40px', 'height': '40px'}),
            box('y', const {'display': 'inline-block'}, tag: 'button', kids: [_text('a', 'Save')]),
            _el('b', const {'width': '100%'}, kids: [_text('c', 'Line')]),
          ],
        ),
      ]);
      expect(code, isNot(contains('Wrap(')));
    });

    test('the margins of an item count against its least width', () {
      String column(int width) => _emit(width: 800, [
        _el(
          'col',
          {..._column, 'width': '${width}px'},
          kids: [
            box(
              't',
              const {'min-width': 'min-content', 'margin-left': '40px', 'margin-right': '40px', 'height': '20px'},
              kids: [
                box('i', const {'width': '240px', 'height': '20px'}),
              ],
            ),
          ],
        ),
      ]);
      expect(column(300), contains('FlexLine('));
      expect(column(340), isNot(contains('FlexLine(')));
    });

    group('a scroller', () {
      test('whose child fills it keeps the depth it is given', () {
        final code = _emit([
          _el(
            'port',
            {..._column, 'height': '120px', 'overflow-x': 'hidden', 'overflow-y': 'auto'},
            kids: [
              box('grow', const {'flex-grow': '1'}, kids: [_text('a', 'First')]),
            ],
          ),
        ]);
        expect(code, contains('ScrollBox('));
        expect(code, contains('maxHeight: double.infinity'));
      });

      test('stretched to its row keeps its lines in the middle', () {
        final code = _emit([
          _el(
            'row',
            {..._row, 'height': '200px'},
            kids: [
              _el(
                'port',
                {
                  ..._column,
                  'flex-grow': '1',
                  'overflow-x': 'hidden',
                  'overflow-y': 'auto',
                  'justify-content': 'center',
                },
                kids: [_text('a', 'First')],
              ),
            ],
          ),
        ]);
        expect(code, contains('ScrollBox('));
      });
    });

    group('a card stretched to its row', () {
      String cards(Object cover) => _emit(width: 1280, [
        _el(
          'grid',
          const {'display': 'grid', 'grid-template-columns': '2fr minmax(0, 1fr)', 'column-gap': '24px'},
          kids: [
            _el(
              'card',
              _column,
              kids: [
                cover,
                box('cta', const {'margin-top': 'auto', 'height': '40px'}),
              ],
            ),
            box('tall', const {'height': '300px'}),
          ],
        ),
      ]);

      test('is asked for its depth where every part of it can answer', () {
        final code = cards(_text('t', 'Title'));
        expect(code, contains('IntrinsicHeight('));
        expect(code, contains('Spacer()'));
      });

      test('is not where a part is as deep as a width it is not asked at', () {
        for (final cover in [
          box('cover', const {'width': '256px', 'aspect-ratio': '16 / 9'}),
          _el('cover', const {'width': '100px'}, kids: [_text('t', _wide)]),
        ]) {
          final code = cards(cover);
          expect(code, contains('AutoEdges('));
          expect(code, isNot(contains('IntrinsicHeight(')));
        }
      });
    });

    test('a ratio box in an item as wide as its content keeps that width', () {
      // A Flexible hands its room to a box of width 100%; CSS gives it the
      // width of the item's content, which is nothing.
      final code = _emit([
        _el(
          'outer',
          {..._row, 'align-items': 'center', 'column-gap': '8px'},
          kids: [
            _el(
              'inner',
              {..._row, 'column-gap': '8px', 'padding-left': '12px', 'padding-right': '12px'},
              kids: [
                _el(
                  'col',
                  {..._column, 'align-items': 'flex-start'},
                  kids: [
                    box('art', const {'width': '100%', 'aspect-ratio': '1 / 1'}),
                  ],
                ),
              ],
            ),
          ],
        ),
      ]);
      expect(code, contains('IntrinsicWidth('));
      expect(code, contains('FlexLine('));
    });

    test('a picture of a stated width has the depth its ratio gives it stated', () {
      // Without it the grid row asks at the width of its column, and is as
      // deep as a picture that wide.
      String card(Object cover) => _emit(width: 1280, [
        _el(
          'grid',
          const {'display': 'grid', 'grid-template-columns': 'minmax(0, 1fr) minmax(0, 1fr)', 'column-gap': '12px'},
          kids: [
            _el(
              'card',
              {..._column, 'align-items': 'center'},
              kids: [
                _el('body', {..._column, 'align-items': 'flex-start'}, kids: [cover, _text('t', 'Riley Chen')]),
              ],
            ),
            box('tall', const {'height': '120px'}),
          ],
        ),
      ]);
      final byRatio = card(box('cover', const {'width': '240px', 'aspect-ratio': '16 / 9'}));
      expect(byRatio, contains('width: 240, height: 135'));
      expect(byRatio, card(box('cover', const {'width': '240px', 'height': '135px'})));
    });

    test('a bar as wide as the texts beside it keeps their width', () {
      final code = _emit([
        _el(
          'row',
          {..._row, 'column-gap': '8px', 'justify-content': 'space-between'},
          kids: [
            _el(
              'col',
              {..._column, 'align-items': 'flex-start'},
              kids: [
                _text('a', 'Riley Chen'),
                box('b', const {'width': '100%', 'height': '4px'}),
              ],
            ),
            _text('w', 'Pro'),
          ],
        ),
      ]);
      expect(code, contains(RegExp(r'(IntrinsicWidth|ShrinkWidth)\(')));
    });

    test('an auto side margin in a centred column keeps its AutoEdges', () {
      final code = _emit([
        _el(
          'col',
          {..._column, 'align-items': 'center'},
          kids: [
            _text('a', 'Riley'),
            box('b', const {'width': '32px', 'height': '32px', 'margin-left': 'auto'}),
          ],
        ),
      ]);
      expect(code, contains('AutoEdges('));
    });

    test('the reference lowering counts its gaps as it did', () {
      final page = Page.fromJson({
        'viewport': {'width': 1280, 'height': 844},
        'root': _el(
          'body',
          const {},
          tag: 'body',
          kids: [
            _el(
              'grid',
              const {'display': 'grid', 'grid-template-columns': 'auto minmax(0, 1fr)', 'justify-items': 'start'},
              kids: [
                box('card', const {'width': 'min(100%, 320px)', 'aspect-ratio': '2 / 1'}, kids: [_text('t', 'Title')]),
                _el(
                  'side',
                  {..._column, 'width': '100%'},
                  kids: [
                    _picture('pic', style: const {'width': 'min(100%, 320px)'}),
                  ],
                ),
              ],
            ),
          ],
        ),
      }, id: 'w6');
      final emitter = Emitter(page, Tokens(), options: _reference)..lower();
      emitter.render();
      expect(emitter.stats.gaps, {'width: min': 8});
    });
  });
}
