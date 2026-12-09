import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  String emit(String shadow, {String? color}) {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'parent',
        'tag': 'div',
        'style': {'color': '#6e6e6a'},
        'children': [
          {
            'id': 'badge',
            'tag': 'div',
            'style': {'width': '24px', 'height': '24px', 'box-shadow': shadow, if (color != null) 'color': color},
          },
        ],
      },
    }, id: 'badge');
    return (Emitter(page, Tokens())..lower()).render();
  }

  test('omitted and explicit currentColor use the inherited ink on a box without text', () {
    for (final value in ['inset 0 0 0 2px', 'currentColor 0 0 0 2px inset']) {
      expect(emit(value), contains('Color(0xFF6E6E6A)'));
    }
  });

  test('an explicit element color overrides the inherited ink', () {
    expect(emit('0 0 0 2px currentColor', color: 'red'), contains('Color(0xFFFF0000)'));
    expect(emit('0 0 0 2px blue', color: 'red'), contains('Color(0xFF0000FF)'));
  });
}
