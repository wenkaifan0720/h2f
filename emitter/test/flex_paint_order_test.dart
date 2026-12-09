import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// A static flex item that is a stacking context paints in the z-index 0
/// layer (CSS 2.1 Appendix E, step 8), over a later static item pulled
/// back over it.
void main() {
  String emit(Map<String, Object?> photoStyle) {
    final page = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex'},
            'children': [
              {
                'id': 'photo',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '120px',
                  'height': '120px',
                  'flex-shrink': '0',
                  'background-color': 'rgb(200, 100, 50)',
                  ...photoStyle,
                },
              },
              {
                'id': 'arc',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '120px',
                  'height': '120px',
                  'flex-shrink': '0',
                  'margin-left': '-26px',
                  'background-color': 'rgb(0, 0, 0)',
                },
              },
            ],
          },
        ],
      },
    }, id: 'row');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, plain: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  test('a filtered item paints over a later item pulled back over it', () {
    final code = emit({'filter': 'brightness(0.9)'});
    expect(code, contains("z: 1, child: ColorFiltered(key: Key('photo')"));
  });

  test('an item at opacity under 1 does too', () {
    final code = emit({'opacity': '0.8'});
    expect(code, contains("z: 1, child: Opacity(key: Key('photo')"));
  });

  test('a plain item paints in document order', () {
    final code = emit({});
    expect(code, isNot(contains('z: 1')));
  });
}
