import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('the padding-edge ellipse excludes the left and top borders independently', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'tile',
        'tag': 'div',
        'style': {
          'width': '100px',
          'height': '50px',
          'border-top-left-radius': '30px 15px',
          'border-left-width': '4px',
          'border-left-style': 'solid',
          'border-top-width': '2px',
          'border-top-style': 'solid',
          'box-shadow': 'inset 0px 2px 0px red',
        },
      },
    }, id: 'tile');
    expect((Emitter(page, Tokens())..lower()).render(), matches(RegExp(r'\.elliptical\(26, 13,?\)')));
  });
}
