import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// A flex row whose one item is a run of text is an Align round the text at
/// its own width, placed by justify-content and align-items (a tab or a
/// badge of `display: flex; align-items: center; justify-content: center`).
void main() {
  String emit(Map<String, String> style) {
    final page = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '13px', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {
            'id': 'tab',
            'tag': 'a',
            'style': {'display': 'flex', 'width': '36px', 'height': '36px', ...style},
            'children': [
              {'text': 'NA'},
            ],
          },
        ],
      },
    }, id: 'tab');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, plain: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  test('a centred run of text', () {
    final code = emit({'align-items': 'center', 'justify-content': 'center'});
    expect(code, contains('alignment: .center,'));
    expect(code, contains(RegExp(r"child: (?:const )?Text\('NA'")));
    expect(code, isNot(contains("FlexLine(key: Key('tab')")));
  });

  test('a stretched run of text sits at the top', () {
    expect(emit({'justify-content': 'flex-end'}), contains('alignment: .topRight,'));
  });

  test('a reversed line is a Row from right to left, its text no wider than it is', () {
    final code = emit({'flex-direction': 'row-reverse'});
    expect(code, contains('textDirection: .rtl'));
    expect(code, contains('widthFactor: 1'));
    expect(code, isNot(contains('FlexLine(')));
    expect(code, isNot(contains('alignment: .center')));
  });
}
