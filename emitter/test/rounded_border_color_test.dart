import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('curved solid borders keep the painted color on each side', () {
    const sides = ['top', 'right', 'bottom', 'left'];
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'ring',
        'tag': 'div',
        'style': {
          'width': '40px',
          'height': '40px',
          for (final s in sides) 'border-$s-width': '4px',
          for (final s in sides) 'border-$s-style': 'solid',
          for (final s in sides) 'border-$s-color': s == 'top' ? '#123456' : '#abcdef',
          for (final s in ['top-left', 'top-right', 'bottom-right', 'bottom-left']) 'border-$s-radius': '50%',
        },
      },
    }, id: 'ring');
    final source = (Emitter(page, Tokens())..lower()).render();
    expect(source, contains('MiteredBorder('));
    expect(source.toUpperCase(), contains('0XFF123456'));
    expect(source.toUpperCase(), contains('0XFFABCDEF'));
  });
}
