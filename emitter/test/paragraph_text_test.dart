import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

const normal = {'font-size': '16px', 'line-height': '20px', 'font-weight': '400'};
Map<String, Object> strong(String text) => {
  'id': 'e1',
  'tag': 'strong',
  'text': {...normal, 'font-weight': '700'},
  'children': [
    {'text': text},
  ],
};

String emit(List<Map<String, Object>> children, {String whitespace = 'normal', String? tracking}) {
  final page = Page.fromJson({
    'frame': 'e0',
    'root': {
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block'},
      'text': {...normal, 'white-space': whitespace, if (tracking != null) 'letter-spacing': tracking},
      'children': children,
    },
  }, id: 'paragraph');
  return (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
}

void main() {
  test('a slash stays with an ASCII letter, including across a styled span', () {
    final plain = emit([
      {'text': 'and/or 1/2'},
    ]);
    expect(plain, contains(r"Text('and/${_wordJoiner}or 1/2'"));
    expect(plain, contains(r"const _wordJoiner = '\u2060';"));
    final rich = emit([
      {'text': 'and/'},
      strong('or'),
    ]);
    expect(rich, contains(r"TextSpan(text: 'and/${_wordJoiner}'"));
    expect(rich, contains('Text.rich('));
  });

  test('a forced break, a digit and nonwrapping text need no joiner', () {
    expect(
      emit([
        {'text': '1/2 /'},
        {'id': 'e1', 'tag': 'br'},
        {'text': 'next'},
      ]),
      isNot(contains('_wordJoiner')),
    );
    expect(
      emit([
        {'text': 'and/or'},
      ], whitespace: 'nowrap'),
      isNot(contains('_wordJoiner')),
    );
  });

  test('mixed native spans share the half-spacing correction only when tracking is uniform', () {
    String heading(String innerTracking, String word) => emit([
      {'text': 'Slow bread for '},
      {
        ...strong(word),
        'text': {...normal, 'font-style': 'italic', 'letter-spacing': innerTracking},
      },
      {'text': ' mornings.'},
    ], tracking: '-1.9px');

    final uniform = heading('-1.9px', 'early');
    expect(uniform, contains('Text.rich('));
    expect(uniform, contains(RegExp(r'Offset\(0\.95, 0,?\)')));
    expect(heading('-0.5px', 'early'), isNot(contains('Transform.translate(')));
    expect(heading('-1.9px', 'عربي'), isNot(contains('Transform.translate(')));
  });

  test('a single strong span supplies the style for the plain Text', () {
    final code = emit([strong('maps@x')]);
    expect(code, contains(RegExp(r"Text\('maps@x', style: (?:const )?TextStyle\([^)]*fontWeight: \.w700")));
  });
}
