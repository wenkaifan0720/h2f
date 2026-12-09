import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('currentColor in SVG follows the color declaration over its inherited text record', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'icon',
        'tag': 'svg',
        'style': {'width': '24px', 'height': '24px', 'color': '#1e5a44'},
        'text': {'color': '#141a1f'},
        'svg': '<svg viewBox="0 0 24 24" fill="currentColor"><rect width="24" height="24"/></svg>',
      },
    }, id: 'icon');
    expect((Emitter(page, Tokens())..lower()).render(), contains('Color(0xFF1E5A44)'));
  });
}
