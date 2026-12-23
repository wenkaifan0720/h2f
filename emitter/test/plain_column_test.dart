import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// Flex columns that lay out as a Flutter `Column` does (css-flexbox-1 9.7).
void main() {
  Map<String, Object?> block(String id, String text) => {
    'id': id,
    'tag': 'div',
    'style': {'display': 'block'},
    'children': [
      {'text': text},
    ],
  };

  String emit(
    Map<String, Object?> parentStyle,
    Map<String, Object?> columnStyle, {
    Map<String, Object?> second = const {},
    bool referenceOnly = false,
  }) {
    final page = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '13px', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': parentStyle,
            'children': [
              {
                'id': 'col',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', ...columnStyle},
                'children': [
                  block('a', 'one'),
                  {
                    ...block('b', 'two two'),
                    'style': {'display': 'block', ...second},
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'col');
    final emitter = Emitter(
      page,
      Tokens(),
      options: Options(keys: true, plain: true, referenceOnly: referenceOnly),
    )..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  test('a column that centres its items gives each its fit-content width', () {
    final code = emit({'display': 'block'}, {'align-items': 'center', 'row-gap': '4px'});
    // CrossAxisAlignment.center is Flutter's Column default, so argDefaults strips it.
    expect(code, contains("Column(key: Key('col'), spacing: 4"));
    expect(code, isNot(contains('crossAxisAlignment:')));
    expect(code, isNot(contains('FlexLine')));
    // A block holding a multi-child column (not inherently content-wide) still gets IntrinsicWidth.
    final withNested = emit(
      {'display': 'block'},
      {'align-items': 'center', 'row-gap': '4px'},
      second: {'display': 'flex', 'flex-direction': 'column'},
    );
    expect(withNested, contains("Column(key: Key('col'), spacing: 4"));
    expect(withNested, isNot(contains('crossAxisAlignment:')));
  });

  test('a centred column with an item that stretches itself lowers in plain mode and stays a flex line in reference mode', () {
    final ref = emit(
      {'display': 'block'},
      {'align-items': 'center'},
      second: {'align-self': 'stretch'},
      referenceOnly: true,
    );
    expect(ref, isNot(contains("Column(key: Key('col')")));
    final plain = emit({'display': 'block'}, {'align-items': 'center'}, second: {'align-self': 'stretch'});
    expect(plain, contains("Column(key: Key('col'), children:"));
    expect(plain, isNot(contains('crossAxisAlignment:')));
    expect(plain, contains('SizedBox(width: double.infinity'));
  });

  test('a centred column of a wide flex row item stays a flex line', () {
    // The row's least width may be more than the column's: CSS lets it out.
    final code = emit(
      {'display': 'block'},
      {'align-items': 'flex-start'},
      second: {'display': 'flex', 'width': 'auto'},
      referenceOnly: true,
    );
    expect(code, isNot(contains("Column(key: Key('col')")));
  });

  test('a column a flex row stretches is a Column', () {
    final code = emit({'display': 'flex'}, {});
    expect(code, contains("Column(key: Key('col'), crossAxisAlignment: .stretch"));
  });

  test('a column a flex row centres is a Column as tall as its items', () {
    final code = emit({'display': 'flex', 'align-items': 'center'}, {});
    expect(
      code,
      contains(
        "Column(key: Key('col'), mainAxisSize: .min, crossAxisAlignment: .stretch",
      ),
    );
  });

  test('a column a flex row of a stated height centres stays a flex line', () {
    // The row's line may be shorter than the column's items.
    final code = emit({'display': 'flex', 'align-items': 'center', 'height': '20px'}, {});
    expect(code, isNot(contains("Column(key: Key('col')")));
  });
}
