import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('a repeating full-size gradient lays out its tile inside the border', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'tag': 'div',
        'style': {
          'width': '40px',
          'height': '40px',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'transparent',
          'background-image': 'linear-gradient(white, black)',
          'background-origin': 'padding-box',
          'background-size': 'cover',
        },
      },
    }, id: 'sleeve');
    final source = (Emitter(page, Tokens())..lower()).render();
    expect(source, contains('GradientBand('));
    expect(source, contains('repeatY: true'));
    expect(source, contains('top: 1'));
  });
}
