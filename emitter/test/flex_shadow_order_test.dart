import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  String emit({required bool paintWrapper}) {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column'},
        'children': [
          {
            'id': 'wrapper',
            'tag': 'div',
            'style': {'display': 'flex', if (paintWrapper) 'background-color': 'red'},
            'children': [
              {
                'id': 'card',
                'tag': 'div',
                'style': {'position': 'relative', 'height': '20px', 'box-shadow': 'black 0px 4px 8px'},
              },
            ],
          },
          {
            'id': 'later',
            'tag': 'div',
            'style': {'height': '20px', 'background-color': 'white'},
          },
        ],
      },
    }, id: 'shadow');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, referenceOnly: true))..lower();
    return emitter.render();
  }

  test('the wrapper carrying only the positioned card paints over the later static item', () {
    final code = emit(paintWrapper: false);
    expect(code, matches(RegExp(r"FlexCell\([^)]*z: 1, child: [^(]+\(key: Key\('wrapper'\)")));
    expect(code.indexOf("Key('wrapper')"), lessThan(code.indexOf("Key('later')")));
  });

  test('a wrapper that also paints a background cannot be lifted as one item', () {
    expect(emit(paintWrapper: true), isNot(contains('z: 1,')));
  });
}
