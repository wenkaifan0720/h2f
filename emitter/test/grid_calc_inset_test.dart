import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// An absolutely positioned box of a grid whose insets are a share and a
/// length at once (`calc(50% - 18px)`) is a TrackCell where the grid's
/// padding box is a known size, so it paints in z-index order among the
/// grid's items: a focus chip's blurred glow at z-index -1 over its opaque
/// pseudo-element fills at -2 (CSS 2.1 Appendix E).
void main() {
  String emit(String width) {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'chip',
            'tag': 'span',
            'style': {
              'display': 'grid',
              'position': 'relative',
              'isolation': 'isolate',
              'width': width,
              'height': '22px',
            },
            'children': [
              {
                'id': 'fill',
                'tag': 'i',
                'style': {
                  'position': 'absolute',
                  'z-index': '-2',
                  'top': '0px',
                  'right': '0px',
                  'bottom': '0px',
                  'left': '0px',
                  'background-color': 'black',
                },
              },
              {
                'id': 'glow',
                'tag': 'i',
                'style': {
                  'position': 'absolute',
                  'z-index': '-1',
                  'top': 'calc(50% - 18px)',
                  'right': 'calc(50% - 18px)',
                  'bottom': 'calc(50% - 18px)',
                  'left': 'calc(50% - 18px)',
                  'background-color': 'white',
                },
              },
            ],
          },
        ],
      },
    }, id: 'chip');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  test('insets resolved against a grid of a stated size', () {
    expect(emit('22px'), contains('TrackCell(z: -1, positioned: true, left: -7, right: -7, top: -7, bottom: -7,'));
  });

  test('a grid of no stated width keeps the box out of its tracks', () {
    expect(emit('auto'), isNot(contains('TrackCell(z: -1')));
  });
}
