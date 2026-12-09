import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  for (final rounded in [false, true]) {
    test('border and background share a snapped paint box (rounded: $rounded)', () {
      final page = Page.fromJson({
        'viewport': {'width': 200, 'height': 100},
        'root': {
          'id': 'card',
          'tag': 'div',
          'style': {
            'width': '140px',
            'height': '44px',
            'background-color': '#29292d',
            for (final side in ['top', 'right', 'bottom', 'left']) ...{
              'border-$side-width': '1px',
              'border-$side-style': 'solid',
              'border-$side-color': 'rgba(255,255,255,0.12)',
            },
            if (rounded)
              for (final corner in ['top-left', 'top-right', 'bottom-right', 'bottom-left'])
                'border-$corner-radius': '999px',
          },
        },
      }, id: 'card');
      expect((Emitter(page, Tokens(), options: const Options(referenceOnly: true))..lower()).render(), contains('SnappedBackground('));
    });
  }
}
