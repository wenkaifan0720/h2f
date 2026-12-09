import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// A photo with a filter in a static item that paints (a round backing),
/// before an item pulled back over it: the photo is lifted out of its item
/// to paint with the line's positioned layer (CSS 2.1 Appendix E, step 8),
/// the backing stays in its turn.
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
                'id': 'ring',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'align-items': 'center',
                  'justify-content': 'center',
                  'width': '128px',
                  'height': '128px',
                  'flex-shrink': '0',
                  'border-top-left-radius': '999px',
                  'border-top-right-radius': '999px',
                  'border-bottom-left-radius': '999px',
                  'border-bottom-right-radius': '999px',
                  'background-color': 'rgb(240, 200, 120)',
                },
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
                ],
              },
              {
                'id': 'next',
                'tag': 'div',
                'style': {'display': 'flex', 'margin-left': '-26px', 'flex-shrink': '0'},
                'children': [
                  {
                    'id': 'arc',
                    'tag': 'div',
                    'style': {
                      'display': 'block',
                      'width': '120px',
                      'height': '120px',
                      'flex-shrink': '0',
                      'background-color': 'rgb(0, 0, 0)',
                    },
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'row');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, plain: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  test('the filtered photo is lifted out of its painted item', () {
    final code = emit({'filter': 'brightness(0.9)'});
    expect(code, contains(RegExp(r"FlexLine\(key: (?:const )?Key\('row'\), liftScope: true")));
    expect(code, contains(RegExp(r"Lifted\(child: ColorFiltered\(key: (?:const )?Key\('photo'\)")));
    // The item itself keeps its turn.
    expect(code, isNot(contains('z: 1')));
  });

  test('a photo with no stacking context is not lifted', () {
    final code = emit({});
    expect(code, isNot(contains('Lifted(')));
    expect(code, isNot(contains('liftScope')));
  });
}
