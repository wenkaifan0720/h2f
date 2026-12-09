import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('a gradient clipped to glyphs also clips at the background painting area', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'title',
        'tag': 'div',
        'style': {
          'width': '20px',
          'background-image': 'linear-gradient(red, blue)',
          'background-clip': 'text',
          '-webkit-text-fill-color': 'transparent',
        },
        'children': [
          {'textNode': 'Overflowing'},
        ],
      },
    }, id: 'title');
    expect((Emitter(page, Tokens())..lower()).render(), matches(RegExp(r'ClipRect\(\s*child: ShaderMask\(')));
  });
}
