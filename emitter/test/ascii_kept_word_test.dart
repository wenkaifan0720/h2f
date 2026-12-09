import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// Blink breaks no line after a solidus between printable ASCII characters
/// (LineBreakData::FillAscii); Skia does before a letter. In a Text, join
/// that pair so both engines keep the same word together.
void main() {
  String emit(String text, {String whiteSpace = 'normal'}) {
    final page = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block', 'width': '112px'},
        'text': {'font-size': '16px', 'line-height': '20px', 'white-space': whiteSpace, 'color': 'rgb(0, 0, 0)'},
        'children': [
          {'text': text},
        ],
      },
    }, id: 'slash');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, plain: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  test('a solidus before a letter keeps its word in a Text', () {
    for (final s in ['The ferry 4:35/weekday returns.', 'Pick red and/or blue.']) {
      final result = emit(s);
      expect(result, contains('Text('));
      expect(result, contains(r'/${_wordJoiner}'));
      expect(result, isNot(contains('InlineFlow(')));
    }
  });

  test('a solidus before a digit, or text that does not wrap, stays a Text', () {
    expect(emit('Mix 1/2 cup of flour.'), isNot(contains('InlineFlow(')));
    expect(emit('The ferry 4:35/weekday returns.', whiteSpace: 'nowrap'), isNot(contains('InlineFlow(')));
  });
}
