import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// A grid's items paint in CSS 2.1 Appendix E order: those in the flow, then
/// the positioned ones at z-index auto in tree order, absolutely positioned
/// or not (a comic badge: a positioned picture, then a positioned label over
/// it).
void main() {
  String emit({required String label}) {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'badge',
            'tag': 'div',
            'style': {'display': 'grid', 'position': 'relative', 'width': '46px', 'height': '46px'},
            'children': [
              {
                'id': 'shape',
                'tag': 'div',
                'style': {
                  'position': 'absolute',
                  'top': '0px',
                  'right': '0px',
                  'bottom': '0px',
                  'left': '0px',
                  'background-color': 'black',
                },
              },
              {
                'id': 'label',
                'tag': 'div',
                'style': {'position': label, 'height': '10px', 'background-color': 'white'},
              },
            ],
          },
        ],
      },
    }, id: 'badge');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true))..lower();
    return emitter.render();
  }

  test('a positioned label paints over the absolutely positioned shape before it', () {
    final code = emit(label: 'relative').replaceAll(RegExp(r'\s+'), ' ');
    expect(code.indexOf("Key('shape')"), lessThan(code.indexOf("Key('label')")));
    expect(RegExp(r'TrackCell\([^)]*z: 1,').allMatches(code).length, 2);
  });

  test('a static label stays under the absolutely positioned shape', () {
    final code = emit(label: 'static').replaceAll(RegExp(r'\s+'), ' ');
    expect(code.indexOf("Key('shape')"), lessThan(code.indexOf("Key('label')")));
    expect(RegExp(r'TrackCell\([^)]*z: 1,').allMatches(code).length, 1);
  });
}
