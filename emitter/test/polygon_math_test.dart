import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('polygon comparisons use their painted extent inside nested arithmetic', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'tag': 'div',
        'style': {
          'clip-path': 'polygon(max(0px, 50% - 2px) 0, 100% 100%, 0 calc(100% - max(0px, 50% - 2px)))',
          'background-color': 'red',
        },
      },
    }, id: 'cut');
    final source = (Emitter(page, Tokens())..lower()).render();
    expect(source, contains('resolveX:'));
    expect(source, contains('resolveY:'));
    expect(source, contains('math.max<double>'));
    expect(source, contains('extent * 0.5'));
  });
}
