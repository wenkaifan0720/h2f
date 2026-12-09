import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  String source(String clip) {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'cut',
        'tag': 'div',
        'style': {'width': '80px', 'height': '40px', 'background-color': 'red', 'clip-path': clip},
      },
    }, id: 'shape');
    return (Emitter(page, Tokens())..lower()).render();
  }

  test('polygon coordinates keep both the fraction of the box and the fixed inset', () {
    final dart = source('border-box polygon(evenodd, 0 0, calc(100% - 6px) 50%, 0 100%)');
    expect(dart, contains('PolygonClip('));
    expect(dart, matches(RegExp(r'x: -6,\s*xShare: 1,\s*yShare: 0\.5')));
    expect(dart, contains('evenOdd: true'));
  });

  test('a padding-box polygon requires a different reference box', () {
    expect(source('polygon(0 0, 100% 0, 0 100%) padding-box'), isNot(contains('PolygonClip(')));
  });
}
