import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  String markup(String style) {
    final page = Page.fromJson({
      'viewport': {'width': 40, 'height': 40},
      'root': {
        'tag': 'svg',
        'style': {'width': '22px', 'height': '22px', 'transform': 'rotate(90deg)', 'opacity': '0.5'},
        'svg': '<svg width="18" height="18" viewBox="0 0 18 18" style="$style">'
            '<path d="M3 9H15" stroke="red"/></svg>',
      },
    }, id: 'icon');
    final pictures = <String, String>{};
    (Emitter(page, Tokens(), svgs: pictures)..lower()).render();
    return pictures.keys.single;
  }

  test('the box transform, opacity, and redundant width/height of an inline svg stay out of its picture', () {
    final m = markup('width:22px;height:22px;transform:rotate(90deg);opacity:.5;color:#144dae');
    expect(m, contains('style="color:#144dae"'));
    expect(m, isNot(contains('width:22px')));
    expect(m, isNot(contains('height:22px')));
    expect(m, isNot(contains('rotate(90deg)')));
    expect(m, isNot(contains('opacity')));
  });

  test('a style attribute of box properties only is dropped whole', () {
    expect(markup('transform: translateX(10px); transform-origin: 0 0'), isNot(contains('style=')));
  });
}
