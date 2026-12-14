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

  test('hyphenated and space-slash tokens inside auto-min grid/flex use LineBox for true min-content width', () {
    String emitInParent(String text, Map<String, Object> parent) {
      final page = Page.fromJson({
        'frame': 'e0',
        'root': {
          ...parent,
          'children': [
            {
              'id': 'e1',
              'tag': 'div',
              'style': {'display': 'block'},
              'text': normal,
              'children': [
                {'text': text},
              ],
            },
          ],
        },
      }, id: 'hyphen_min');
      return (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    }

    final autoTrackGrid = <String, Object>{
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'grid', 'grid-template-columns': 'repeat(4, auto)'},
    };
    final plainFrGrid = <String, Object>{
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'grid', 'grid-template-columns': 'repeat(4, 1fr)'},
    };
    final rowFlex = <String, Object>{
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'flex', 'flex-direction': 'row'},
    };
    final responsiveGrid = <String, Object>{
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block'},
      'ranges': [
        {
          'min': 768,
          'max': null,
          'style': {'display': 'grid', 'grid-template-columns': 'repeat(4, 1fr)'},
        },
      ],
    };
    final plainBlock = <String, Object>{
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block'},
    };

    // Inside auto-min Tracks grid / responsive grid: inserts U+200B after breakable hyphens + LineBox.
    final gridCode = emitInParent('FRM-142', autoTrackGrid);
    expect(gridCode, contains(r'LineBox('));
    expect(gridCode, contains(r"Text('FRM-\u200B142'"));

    // A plain lowered `repeat(4, 1fr)` grid (`Row` + `Expanded`) passes tight width directly
    // without querying minIntrinsicWidth, so short hyphenated text stays stock Text.
    final plainGridCode = emitInParent('FRM-142', plainFrGrid);
    expect(plainGridCode, contains('Expanded('));
    expect(plainGridCode, isNot(contains('LineBox(')));
    expect(plainGridCode, contains("Text('FRM-142')"));

    final respCode = emitInParent('us-east-1 · eu-central', responsiveGrid);
    expect(respCode, contains(r'LineBox('));
    expect(respCode, contains(r"Text('us-\u200Beast-\u200B1 · eu-\u200Bcentral'"));

    // Space-slash (`7:54 /mi`) inside auto-min Tracks grid or horizontal flex row gets LineBox so Skia honors U+200B minIntrinsicWidth.
    final paceGridCode = emitInParent('7:54 /mi', autoTrackGrid);
    expect(paceGridCode, contains(r'LineBox('));
    expect(paceGridCode, contains(r"Text('7:54 \u200B/${_wordJoiner}mi'"));

    final paceFlexCode = emitInParent('7:54 /mi', rowFlex);
    expect(paceFlexCode, contains(r'LineBox('));
    expect(paceFlexCode, contains(r"Text('7:54 \u200B/${_wordJoiner}mi'"));

    // Plain horizontal flex rows keep hyphenated labels clean without mutating string text.
    final rowLabelCode = emitInParent('prod-us-east', rowFlex);
    expect(rowLabelCode, contains("Text('prod-us-east'"));
    expect(rowLabelCode, isNot(contains(r'\u200B')));

    // Ordinary block text stays stock Text with no U+200B or LineBox clutter.
    final blockCode = emitInParent('Real-time FRM-142', plainBlock);
    expect(blockCode, isNot(contains('LineBox(')));
    expect(blockCode, isNot(contains(r'\u200B')));

    // When a longer non-hyphen word already governs min-content width, skip U+200B and LineBox.
    final dominatedCode = emitInParent('real-time observability', autoTrackGrid);
    expect(dominatedCode, isNot(contains('LineBox(')));
    expect(dominatedCode, isNot(contains(r'\u200B')));

    // Leading minus signs and double-hyphens are not breakable hyphens.
    final negCode = emitInParent('-42 (-5%) --flag', autoTrackGrid);
    expect(negCode, isNot(contains('LineBox(')));
    expect(negCode, isNot(contains(r'\u200B')));
  });

  test('fluid font-size with constant fractional line-height ratio emits LineBox(height:)', () {
    final page = Page.fromJson({
      'viewport': {'width': 1440, 'height': 900},
      'bands': [0, 640, 1024],
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'e1',
            'tag': 'h1',
            'style': {'display': 'block'},
            'text': {'font-size': '44px', 'line-height': '47.52px', 'font-weight': '600'},
            'ranges': [
              {
                'min': 0,
                'max': 639,
                'style': const <String, String>{},
                'text': {'font-size': '30.18px', 'line-height': '32.5944px'},
              },
              {
                'min': 640,
                'max': 1023,
                'style': const <String, String>{},
                'text': {'font-size': '38.496px', 'line-height': '41.5757px'},
              },
            ],
            'children': [
              {'text': 'Cast-iron peach tatin with brown-butter caramel'},
            ],
          },
        ],
      },
    }, id: 'fluid_lh');
    final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(code, contains('LineBox('));
    expect(code, contains('height: 1.08'));
  });

  test('font face with broken OS/2 weight 0 defaults to 400 rather than FontWeight.w100', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'fonts': [
        {'family': 'Apple Chancery', 'file': '/System/Library/Fonts/Supplemental/Apple Chancery.ttf', 'weight': '0', 'style': 'normal'},
      ],
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-family': 'Apple Chancery', 'font-size': '24px', 'font-weight': '400'},
        'children': [
          {'text': 'pick cave wall color'},
        ],
      },
    }, id: 'zero_weight');
    final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(code, isNot(contains('FontWeight.w100')));
    expect(code, isNot(contains('.w100')));
  });
}
