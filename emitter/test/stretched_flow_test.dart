import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// A block container its flex row or grid stretches to a height its
/// content fits in lays its children out as a stretching `Column` does.
void main() {
  Map<String, Object?> block(String id, String text) => {
    'id': id,
    'tag': 'div',
    'style': {'display': 'block'},
    'children': [
      {'text': text},
    ],
  };

  String emit(Map<String, Object?> parentStyle) {
    final page = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '13px', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {
            'id': 'p',
            'tag': 'div',
            'style': parentStyle,
            'children': [
              {
                'id': 'flow',
                'tag': 'div',
                'style': {'display': 'block', 'background-color': 'rgb(200, 200, 200)'},
                'children': [block('a', 'one'), block('b', 'two two')],
              },
              block('side', 'a longer run of text that wraps over a few lines'),
            ],
          },
        ],
      },
    }, id: 'flow');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, plain: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  bool column(String code) =>
      code.contains("Column(key: Key('flow'), crossAxisAlignment: .stretch, children: [Text('one', key: Key('a')") ||
      code.contains("Column(crossAxisAlignment: .stretch, children: [Text('one', key: Key('a')");

  test('a grid item in rows its items size is a Column', () {
    final code = emit({'display': 'grid', 'grid-template-columns': '1fr 1fr'});
    expect(column(code), isTrue, reason: code);
  });

  test('a grid item in a row of a stated height stays a flex line', () {
    final code = emit({'display': 'grid', 'grid-template-columns': '1fr 1fr', 'grid-template-rows': '20px'});
    expect(column(code), isFalse, reason: code);
  });

  test('an item of a flex row as tall as its content is a Column', () {
    final code = emit({'display': 'flex'});
    expect(column(code), isTrue, reason: code);
  });

  test('an item of a flex row of a stated height stays a flex line', () {
    final code = emit({'display': 'flex', 'height': '20px'});
    expect(column(code), isFalse, reason: code);
  });
}
