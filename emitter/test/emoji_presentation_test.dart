import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// An emoji presentation sequence (a VS16 after an emoji character, `❤️`)
/// is drawn in the emoji face, where the text's own face has the character
/// as text. On a stated line height, the line stays the text's strut.
void main() {
  String emit(List<Object> children, {String lineHeight = '16px'}) {
    final page = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '11px', 'line-height': lineHeight, 'color': 'rgb(0, 0, 0)'},
        'children': children,
      },
    }, id: 'emoji');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, plain: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  test('a VS16 sequence in a Text is a span in the emoji face, on the strut', () {
    final code = emit([
      {'text': 'Night \u{2764}\u{FE0F} shift'},
    ]);
    expect(code, contains("TextSpan(text: '\u{2764}\u{FE0F}', style:"));
    expect(code, contains("fontFamily: 'Apple Color Emoji'"));
    expect(code, contains('forceStrutHeight: true'));
  });

  test('text presentation stays in the text face', () {
    for (final s in ['Night \u{2764} shift', 'Night \u{2764}\u{FE0E} shift']) {
      final code = emit([
        {'text': s},
      ]);
      expect(code, isNot(contains('StrutStyle(')));
      expect(code, isNot(contains('TextSpan(')));
    }
  });

  test('a normal line height counts the emoji face', () {
    final code = emit([
      {'text': '\u{2764}\u{FE0F}'},
    ], lineHeight: 'normal');
    expect(code, contains("TextSpan(text: '\u{2764}\u{FE0F}', style:"));
    // Plain mode emits Chrome's cross-platform emoji normal line-height (18px at 11px -> 1.6364)
    // so Flutter Web CanvasKit matches Chrome without system Apple Color Emoji.
    expect(code, contains('height: 1.6364'));
    expect(code, isNot(contains('StrutStyle(')));

    // Reference mode delegates to native macOS CoreText via kTextHeightNone.
    final refPage = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '11px', 'line-height': 'normal', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {'text': '\u{2764}\u{FE0F}'},
        ],
      },
    }, id: 'emoji_ref');
    final refCode = (Emitter(refPage, Tokens(), options: const Options(keys: true, referenceOnly: true))..lower())
        .render()
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(refCode, contains('height: kTextHeightNone'));
  });

  test('SMP pictographs without VS16 (🌤, 🌧) route to emoji face with Chrome normal height', () {
    final page = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '18px', 'line-height': 'normal', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {'text': '\u{1F324}'},
        ],
      },
    }, id: 'emoji_smp');
    final code = (Emitter(page, Tokens(), options: const Options(keys: true, plain: true))..lower())
        .render()
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(code, contains("TextSpan(text: '\u{1F324}', style:"));
    expect(code, contains("fontFamily: 'Apple Color Emoji'"));
    // 28px at 18px -> 1.5556
    expect(code, contains('height: 1.5556'));
  });

  test('a VS16 sequence in an InlineFlow is a piece in the emoji face', () {
    final code = emit([
      {'text': 'Night '},
      {
        'id': 'b',
        'tag': 'b',
        'style': {'display': 'inline', 'padding-left': '2px'},
        'children': [
          {'text': 'shift'},
        ],
      },
      {'text': ' \u{2764}\u{FE0F} crew'},
    ]);
    expect(code, contains('InlineFlow('));
    expect(code, contains("InlineText('\u{2764}\u{FE0F}', style:"));
    expect(code, contains("InlineText(' crew')"));
  });

  for (final cluster in ['👩🏽‍❤️‍💋‍👩🏻', '🇨🇦', '1️⃣', '❤️']) {
    test('Text keeps $cluster together in the emoji face', () {
      final code = emit([
        {'text': 'Left $cluster right'},
      ]);
      expect(code, contains("TextSpan(text: 'Left ')"));
      expect(code, contains("TextSpan(text: '$cluster', style: TextStyle(fontFamily: 'Apple Color Emoji'"));
      expect(code, contains("TextSpan(text: ' right')"));
    });

    test('InlineFlow keeps $cluster together in the emoji face', () {
      final code = emit([
        {
          'tag': 'span',
          'style': {'display': 'inline', 'padding-left': '2px'},
          'children': [
            {'text': 'Left $cluster right'},
          ],
        },
      ]);
      expect(code, contains("InlineText('Left ')"));
      expect(code, contains("InlineText('$cluster', style: TextStyle(fontFamily: 'Apple Color Emoji'"));
      expect(code, contains("InlineText(' right')"));
    });
  }
}
