import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  String emit(String image) {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'tag': 'div',
        'style': {'width': '100px', 'height': '40px', 'background-image': image},
      },
    }, id: 'band');
    return (Emitter(page, Tokens())..lower()).render();
  }

  int colors(String source) => RegExp(r'Color\(0x').allMatches(source).length;

  test('an oklab gradient gets the colours oklab gives between its stops', () {
    final source = emit('linear-gradient(90deg in oklab, rgb(233, 56, 57), rgb(7, 77, 204))');
    expect(colors(source), greaterThan(4));
    // Halfway, oklab passes a violet sRGB would draw darker: rgb(147, 72, 147) or so.
    final mid = RegExp(r'Color\(0x[0-9A-F]{2}([0-9A-F]{2})([0-9A-F]{2})([0-9A-F]{2})\)').allMatches(source).map((m) {
      return [for (var i = 1; i <= 3; i++) int.parse(m[i]!, radix: 16)];
    }).where((c) => (c[0] - c[2]).abs() < 12);
    expect(mid, isNotEmpty);
    expect(mid.first[0], greaterThan(130));
  });

  test('an sRGB gradient and one of a single colour keep their stops', () {
    expect(colors(emit('linear-gradient(90deg in srgb, rgb(233, 56, 57), rgb(7, 77, 204))')), 2);
    expect(colors(emit('linear-gradient(90deg in oklab, rgb(7, 77, 204), rgb(7, 77, 204))')), 2);
  });

  test('a radial oklab gradient is blended in oklab too', () {
    expect(colors(emit('radial-gradient(circle in oklab, rgb(233, 56, 57), rgb(7, 77, 204))')), greaterThan(4));
  });
}
