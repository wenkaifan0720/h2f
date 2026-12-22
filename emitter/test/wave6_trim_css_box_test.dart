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

    test('centred texts still stretch', () {
      final code = _emit(
        person([
          _text('name', _wide, style: {'text-align': 'center'}),
          _text('role', 'Owner', style: {'text-align': 'center'}),
        ]),
      );
      expect(code, contains('ShrinkWidth('));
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
}
