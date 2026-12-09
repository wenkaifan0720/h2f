import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('a backdrop filter with visible overflow clips the backdrop before painting its child', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'glass',
        'tag': 'div',
        'style': {'width': '80px', 'height': '24px', 'backdrop-filter': 'blur(5px)'},
        'children': [
          {'id': 'badge', 'tag': 'div', 'style': {'height': '24px', 'box-shadow': '0px 12px 8px red'}},
        ],
      },
    }, id: 'glass');
    final source = (Emitter(page, Tokens())..lower()).render();
    expect(source, matches(RegExp(r'Positioned\.fill\(\s*child: ClipRect\(')));
  });
}
