/// Wave 7: a `LineBox` or `InlineFlow` is written only round text whose lines
/// stock `Text` would set elsewhere. Each group checks a stock lowering beside
/// the cases that must keep css_box.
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
  Map<String, String>? text,
  List<Map<String, Object?>>? ranges,
}) => {
  'id': id,
  'tag': tag,
  'style': {'display': 'block', ...style},
  'text': ?text,
  'ranges': ?ranges,
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

/// Text styled `11px/16.5px` unless told otherwise: Skia sets its line at 17px.
Map<String, String> _type({double size = 11, double line = 16.5}) => {
  'font-size': '${size}px',
  'line-height': '${line}px',
  'color': 'rgb(20, 20, 20)',
};

Map<String, Object?> _text(
  String id,
  String text, {
  double size = 11,
  double line = 16.5,
  Map<String, String> style = const {},
}) => _el(
  id,
  style,
  tag: 'p',
  text: _type(size: size, line: line),
  kids: [text],
);

String _emit(List<Object> kids, {Options options = _plain, int width = 390}) {
  final page = Page.fromJson({
    'viewport': {'width': width, 'height': 844},
    'root': _el('body', const {}, tag: 'body', kids: kids),
  }, id: 'w7');
  return (Emitter(page, Tokens(), options: options)..lower()).render();
}

int _count(String code, String widget) => RegExp('\\b$widget\\(').allMatches(code).length;

/// Whether the `Text` of [text] is the child of a `LineBox`.
bool _boxed(String code, String text) {
  final at = code.indexOf("'$text'");
  expect(at, isNonNegative, reason: '$text is not in the output');
  return RegExp(r'\bLineBox\((?:[^()]|\([^()]*\))*child: (?:const )?Text\(\s*$').hasMatch(code.substring(0, at));
}

/// Whether the `Text` of [text] is height-held by a `ConstrainedBox(minHeight: ...)`.
bool _minHeightBoxed(String code, String text) {
  final at = code.indexOf("'$text'");
  expect(at, isNonNegative, reason: '$text is not in the output');
  return RegExp(
    r'\bConstrainedBox\(constraints:\s*(?:const )?BoxConstraints\(minHeight:\s*[0-9.]+\),\s*child:\s*(?:const )?Text\(\s*$',
  ).hasMatch(code.substring(0, at));
}

const _row = {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'};

/// Two of [row], so that what their lines are rounded by adds up to 1px.
List<Object> _twice(Object Function(String n) row) => [row('1'), row('2')];

/// Rows of a label and a value of one line height.
List<Object> _pairs({
  Map<String, String> style = const {},
  List<Map<String, Object?>>? ranges,
  String label = 'Latency',
  String value = '816ms',
}) => _twice(
  (n) => _el(
    'row$n',
    {..._row, ...style},
    ranges: ranges,
    kids: [
      _text('a$n', '$label $n'),
      _el('w$n', const {}, kids: [_text('b$n', '$value $n')]),
    ],
  ),
);

const _paragraph = 'We are a small design studio in Portland creating lighting and furniture for everyday rituals.';

void main() {
  group('lines of one row', () {
    test('the first of two equal lines holds the row and the other is a Text', () {
      final code = _emit(_pairs());
      expect(_count(code, 'LineBox'), 0);
      for (final n in const ['1', '2']) {
        expect(_minHeightBoxed(code, 'Latency $n'), isTrue);
        expect(_minHeightBoxed(code, '816ms $n'), isFalse);
      }
      // Set at 16px, under the row's 16.5px; Skia would grow the row to 17px.
      expect(code, contains('height: 1.4546'));
    });

    test('a line beside a column that is always taller is a Text', () {
      final code = _emit(
        _twice(
          (n) => _el(
            'row$n',
            _row,
            kids: [
              _el('side$n', const {}, kids: [_text('t$n', 'Title $n', line: 14), _text('s$n', 'Sub $n', line: 14)]),
              _text('b$n', 'Today$n'),
            ],
          ),
        ),
      );
      expect(_count(code, 'LineBox'), 0);
    });

    test('a line in a grid row of a stated height is a Text', () {
      final code = _emit(
        _twice(
          (n) => _el(
            'row$n',
            {'display': 'grid', 'grid-template-columns': '30% 1fr 20%', 'align-items': 'center', 'height': '44px'},
            kids: [
              _text('a$n', 'Mon$n'),
              _el('bar$n', {'height': '4px'}),
              _text('b$n', '71$n'),
            ],
          ),
        ),
      );
      expect(_count(code, 'LineBox'), 0);
    });

    test('a run that is an item of the row is held by a padded one', () {
      final code = _emit(
        _twice(
          (n) => _el(
            'row$n',
            _row,
            text: _type(),
            kids: [
              'Limit $n',
              _el('b$n', {'padding-top': '3px', 'padding-bottom': '3px'}, tag: 'b', text: _type(), kids: ['Sixty$n']),
            ],
          ),
        ),
      );
      expect(_count(code, 'LineBox'), 0);
      for (final n in const ['1', '2']) {
        expect(_minHeightBoxed(code, 'Limit $n'), isFalse);
        expect(_minHeightBoxed(code, 'Sixty$n'), isTrue);
      }
    });

    test('items a list made stay alike', () {
      final code = _emit(
        _twice((n) => _el('row$n', _row, kids: [_text('a$n', 'One$n'), _text('b$n', 'Two$n'), _text('c$n', 'Six$n')])),
      );
      expect(_count(code, 'LineBox'), 0);
      for (final n in const ['1', '2']) {
        for (final label in ['One$n', 'Two$n', 'Six$n']) {
          expect(_minHeightBoxed(code, label), isTrue);
        }
      }
    });

    test('a row that wraps keeps every minHeight box', () {
      final code = _emit(_pairs(style: {'flex-wrap': 'wrap'}));
      expect(_count(code, 'LineBox'), 0);
      expect(_minHeightBoxed(code, '816ms 1'), isTrue);
      expect(_minHeightBoxed(code, '816ms 2'), isTrue);
    });

    test('a row that is a column in one band keeps every minHeight box', () {
      final code = _emit(
        _pairs(
          ranges: [
            {
              'min': 0,
              'max': 359,
              'style': {'flex-direction': 'column'},
            },
          ],
        ),
      );
      expect(_count(code, 'LineBox'), 0);
      expect(_minHeightBoxed(code, '816ms 1'), isTrue);
      expect(_minHeightBoxed(code, '816ms 2'), isTrue);
    });

    test('a line that may wrap in its row keeps its LineBox', () {
      final code = _emit(_pairs(label: 'Latency over the regions', value: 'Median time to the first byte'));
      expect(_boxed(code, 'Median time to the first byte 1'), isTrue);
      expect(_boxed(code, 'Median time to the first byte 2'), isTrue);
    });
  });

  group('lines that move what is under them', () {
    test('stacked lines keep their height', () {
      final code = _emit([_text('a', 'First'), _text('b', 'Second'), _text('c', 'Third')]);
      expect(_count(code, 'LineBox'), 0);
      expect(code, contains('ConstrainedBox('));
      expect(code, contains('minHeight: 16.5'));
      expect(code, contains('height: 1.4546'));
    });

    test('a paragraph of several lines keeps its height', () {
      final code = _emit([_text('a', _paragraph, size: 13, line: 18.2)]);
      expect(_boxed(code, _paragraph), isTrue);
      expect(code, contains('lineHeight: 18.2'));
    });

    test('a paragraph of several lines keeps its height beside a taller item', () {
      final code = _emit([
        _el(
          'row',
          _row,
          kids: [
            _el('pic', {'width': '80px', 'height': '30px', 'flex-shrink': '0', 'background-color': 'rgb(9, 9, 9)'}),
            _text('a', _paragraph, size: 13, line: 18.2),
          ],
        ),
      ]);
      expect(_boxed(code, _paragraph), isTrue);
    });
  });

  group('words kept whole', () {
    String grid(String columns, List<Object> cells, {int width = 390}) => _emit([
      _el('grid', {'display': 'grid', 'grid-template-columns': columns, 'column-gap': '4px'}, kids: cells),
    ], width: width);
    Map<String, Object?> cell(String id, String text, {Map<String, String> style = const {}}) =>
        _text(id, text, size: 10, line: 16, style: style);

    test('a word that fits its own track is a Text', () {
      final code = grid('72px repeat(7, minmax(0px, 1fr))', [
        cell('h', 'Cohort'),
        for (var i = 1; i < 8; i++) cell('w$i', 'W$i'),
      ]);
      expect(_count(code, 'LineBox'), 0);
    });

    test('a word wider than its track keeps its LineBox', () {
      final code = grid('72px repeat(7, minmax(0px, 1fr))', [
        cell('h', 'Cohort'),
        for (var i = 1; i < 8; i++) cell('w$i', 'Retention$i'),
      ]);
      expect(_count(code, 'LineBox'), greaterThanOrEqualTo(1));
      expect(_boxed(code, 'Cohort'), isFalse);
    });

    test('an item over several tracks has the width of them all', () {
      int boxes(String start, String end) => _count(
        grid('repeat(12, minmax(0px, 1fr))', [
          cell('m', 'Extraordinary', style: {'grid-column-start': start, 'grid-column-end': end}),
        ], width: 1280),
        'LineBox',
      );
      expect(boxes('8', '13'), 0);
      expect(boxes('span 6', 'span 6'), 0);
      expect(boxes('8', '9'), 1);
    });

    test('a hyphenated word that fits its share of the row takes no break control', () {
      final code = grid('34% 21% 21% 24%', [
        cell('a', 'Single sign-on'),
        for (final id in const ['b', 'c', 'd']) cell(id, 'Yes'),
      ]);
      expect(_count(code, 'LineBox'), 0);
      expect(code, contains("'Single sign-on'"));
    });

    test('a hyphenated word that sizes its track keeps its break control and LineBox', () {
      final code = grid('auto 1fr', [cell('a', 'ap-northeast-1'), cell('b', 'Yes')]);
      expect(_count(code, 'LineBox'), greaterThanOrEqualTo(1));
      expect(code, contains('${String.fromCharCode(92)}u200B'));
    });
  });

  group('one box on a line of its own', () {
    String button(String label, {double size = 14}) => _emit([
      _el(
        'card',
        {'padding-left': '16px', 'padding-right': '16px'},
        text: _type(size: 14, line: 20),
        kids: [
          _el(
            'cta',
            {
              'display': 'inline-block',
              'padding-top': '10px',
              'padding-bottom': '10px',
              'background-color': 'rgb(9, 9, 9)',
            },
            tag: 'span',
            text: _type(size: size, line: size * 1.5),
            kids: [label],
          ),
        ],
      ),
    ]);

    test('an inline-block that fits on the line at every width needs no InlineFlow', () {
      final code = button('Delete account');
      expect(_count(code, 'InlineFlow'), 0);
      expect(code, contains('Align('));
    });

    test('one whose text wraps on a phone keeps its InlineFlow', () {
      expect(_count(button('Delete the account and every project in it', size: 20), 'InlineFlow'), 1);
    });

    test('one that fits in the wider band alone is an InlineFlow in both', () {
      final code = _emit([
        _el(
          'card',
          {'padding-left': '16px', 'padding-right': '16px'},
          text: _type(size: 14, line: 20),
          ranges: [
            {
              'min': 768,
              'max': null,
              'style': {'padding-left': '24px', 'padding-right': '24px'},
            },
          ],
          kids: [
            _el(
              'cta',
              {'display': 'inline-block', 'background-color': 'rgb(9, 9, 9)'},
              tag: 'span',
              text: _type(size: 20, line: 30),
              kids: ['Delete the account and every project in it'],
            ),
          ],
        ),
      ]);
      expect(_count(code, 'InlineFlow'), 1);
      expect(code, isNot(contains('Align(')));
    });
  });

  test('the reference lowering boxes every line of a row', () {
    final code = _emit(_pairs(), options: _reference);
    expect(_count(code, 'LineBox') + _count(code, 'InlineFlow'), greaterThanOrEqualTo(4));
  });
}
