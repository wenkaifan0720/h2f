import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('a shared parent emits only the nested widgets its build calls', () {
    Map<String, Object> card(String id, String name) => {
      'id': id,
      'tag': 'article',
      'attrs': {'class': 'card'},
      'style': {'display': 'block'},
      'children': [
        {
          'id': '${id}label',
          'tag': 'div',
          'name': name,
          'style': {'display': 'block'},
          'children': [
            {
              'id': '${id}value',
              'tag': 'div',
              'style': {'display': 'block'},
              'children': [
                {'text': name},
              ],
            },
          ],
        },
      ],
    };

    final page = Page.fromJson({
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [card('a', 'Light'), card('b', 'Texture')],
      },
    }, id: 'cards');
    final dart = (Emitter(page, Tokens())..lower()).render();
    // Exclude the constructor declaration itself when looking for a call.
    final defs = RegExp(r'class (_\w+) extends').allMatches(dart).map((m) => m[1]!);
    expect(defs, contains('_Card'));
    for (final name in defs) {
      expect(RegExp('\\b$name\\(').allMatches(dart).length, greaterThan(1), reason: 'no call of $name');
    }
  });
}
