import 'package:h2f/src/css/named.dart';
import 'package:test/test.dart';

void main() {
  test('a calculated percentage has the same color and alpha as its literal value', () {
    final literal = cssColor('color-mix(in srgb, rgb(226, 75, 255) 62%, transparent)');
    expect(literal, 0x9ee24bff);
    for (final stop in ['rgb(226, 75, 255) calc(62%)', 'calc(70% - 8%) rgb(226, 75, 255)']) {
      expect(cssColor('color-mix(in srgb, $stop, transparent)'), literal);
    }
    expect(cssColor('color-mix(in srgb, red 12px, blue)'), isNull);
  });
}
