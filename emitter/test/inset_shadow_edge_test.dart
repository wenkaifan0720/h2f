import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('a sharp inset shadow shares the snapped padding edge and a blurred shadow keeps its painter', () {
    String render(String shadow, {bool referenceOnly = true}) {
      final page = Page.fromJson({
        'viewport': {'width': 100, 'height': 100},
        'root': {
          'tag': 'div',
          'children': [
            {'tag': 'div', 'style': {'height': '30px', 'box-shadow': shadow}},
          ],
        },
      }, id: 'inset');
      return (Emitter(page, Tokens(), options: Options(referenceOnly: referenceOnly))..lower()).render();
    }

    expect(render('inset 0px 0px 0px 1px red'), contains('SnappedBackground('));
    expect(render('inset 0px 0px 4px 1px red'), isNot(contains('SnappedBackground(')));
    expect(render('inset 0px 0px 0px 1px red', referenceOnly: false), isNot(contains('InnerShadow(')));
    expect(render('inset 0px 0px 0px 1px red', referenceOnly: false), contains('.fromBorderSide('));
  });
}
