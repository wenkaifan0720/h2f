import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  for (final kind in ['linear', 'radial']) {
    test('$kind gradient keeps a first color stop that has its own interpolation method', () {
      final page = Page.fromJson({
        'viewport': {'width': 100, 'height': 100},
        'root': {
          'id': 'tile',
          'tag': 'div',
          'style': {
            'width': '40px',
            'height': '40px',
            'background-image': '$kind-gradient(color-mix(in srgb, red 50%, blue), white)',
          },
        },
      }, id: 'tile');
      expect((Emitter(page, Tokens())..lower()).render(), contains('Color(0xFF800080)'));
    });
  }
}
