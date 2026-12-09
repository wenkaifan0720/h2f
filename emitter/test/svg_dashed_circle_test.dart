import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  String draw(String offset, [String dashes = '1,3']) {
    final page = Page.fromJson({
      'viewport': {'width': 40, 'height': 40},
      'root': {
        'tag': 'svg',
        'svg': '<svg viewBox="0 0 40 40"><circle cx="20" cy="20" r="10" pathLength="4" '
            'fill="none" stroke="red" stroke-dasharray="$dashes" stroke-dashoffset="$offset" '
            'stroke-linecap="round" transform="rotate(-90 20 20)"/></svg>',
      },
    }, id: 'ring');
    final pictures = <String, String>{};
    (Emitter(page, Tokens(), svgs: pictures)..lower()).render();
    return pictures.keys.single;
  }

  test('the first dash starts at the positive x-axis before the circle transform', () {
    final markup = draw('0');
    expect(markup, contains('M30 20 A10 10 0 0 1 20 30'));
    expect(markup, contains('stroke-linecap="round"'));
    expect(markup, contains('transform="rotate(-90 20 20)"'));
  });

  test('negative offsets advance through the gap in calibrated path units', () {
    expect(draw('-1'), contains('M20 30 A10 10 0 0 1 10 20'));
    expect(draw('-5'), draw('-1'));
  });

  test('a dash across the starting point is one stroke, without caps at the join', () {
    final d = RegExp(r' d="([^"]*)"').firstMatch(draw('0.5', '1,1'))![1]!;
    expect('M'.allMatches(d), hasLength(2));
  });

  test('a dash over half the circle keeps two distinct arc ends', () {
    final d = RegExp(r' d="([^"]*)"').firstMatch(draw('0', '3,1'))![1]!;
    expect('M'.allMatches(d), hasLength(1));
    expect(RegExp(r'A10 10 0 0 1').allMatches(d), hasLength(2));
  });
}
