import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// Text straight inside a grid is an anonymous grid item (css-grid-1 6.1),
/// placed by the grid's justify-items: centred, it is as wide as its text
/// (a checkout's step badge, `place-items: center` round a numeral; of
/// no stated height here, so it is no one-cell Align).
void main() {
  String emit(String justifyItems) {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'badge',
            'tag': 'b',
            'style': {'display': 'grid', 'width': '24px', 'justify-items': justifyItems},
            'text': {'font-size': '13px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': '2'},
            ],
          },
        ],
      },
    }, id: 'badge');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, referenceOnly: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  test('a centred anonymous item shrinks to its text', () {
    expect(emit('center'), matches(RegExp(r"Tracks\([^\[]*children: \[ShrinkWidth\(")));
  });

  test('a stretched anonymous item fills its area', () {
    expect(emit('normal'), isNot(contains('ShrinkWidth(')));
  });
}
