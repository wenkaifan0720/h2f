import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// A picture that fills a box its layout sizes paints on whole pixels, as
/// Blink paints a replaced element's image (css_box's SnappedPicture).
void main() {
  String emit(Map<String, Object?> imgStyle, {bool sized = true, String src = 'picture:p1', bool plain = false}) {
    final page = Page.fromJson({
      'viewport': {'width': 375, 'height': 200},
      if (sized)
        'pictures': {
          'p1': {'width': 300, 'height': 200},
        },
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'col',
            'tag': 'div',
            'style': {'display': 'block', 'width': '124.67px'},
            'children': [
              {
                'id': 'photo',
                'tag': 'img',
                'attrs': {'src': src},
                'style': {'display': 'block', ...imgStyle},
              },
            ],
          },
        ],
      },
    }, id: 'snap');
    final emitter = Emitter(page, Tokens(), options: Options(keys: true, plain: plain, referenceOnly: !plain))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  test('a cover photo as wide as its column is placed by its size and paints on whole pixels', () {
    final code = emit({'width': '100%', 'height': '80px', 'object-fit': 'cover'});
    expect(
      code,
      contains(
        "SnappedPicture(natural: const Size(300, 200,), fit: .cover, child: Image(image: pictures('p1'), fit: .fill",
      ),
    );
  });

  test('an embedded cover photo retains its bytes and object-position', () {
    final code = emit(
      {'width': '100%', 'height': '80px', 'object-fit': 'cover', 'object-position': '100% 0%'},
      src: 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9ZRcQAAAAASUVORK5CYII=',
    );
    expect(code, contains('SnappedPicture(natural: const Size(1, 1,'));
    expect(code, contains('alignment: .topRight'));
    expect(code, contains('Image.memory(_image'));
  });

  test('a filling photo as wide as its column paints on whole pixels', () {
    final code = emit({'width': '100%', 'height': '80px'});
    expect(code, contains("SnappedPicture(child: Image(image: pictures('p1'), fit: .fill"));
  });

  test('a cover photo of no known size is drawn as it is', () {
    final code = emit({'width': '100%', 'height': '80px', 'object-fit': 'cover'}, sized: false);
    expect(code, contains('fit: .cover'));
    expect(code, isNot(contains('SnappedPicture')));
  });

  test('a photo of whole stated pixels is drawn as it is', () {
    final code = emit({'width': '120px', 'height': '80px', 'object-fit': 'cover'}, plain: true);
    expect(code, contains('Image('));
    expect(code, isNot(contains('SnappedPicture')));
  });

  test('a cover photo in plain mode uses native Image directly', () {
    final code = emit({'width': '100%', 'height': '80px', 'object-fit': 'cover'}, plain: true);
    expect(code, contains('Image('));
    expect(code, contains('fit: .cover'));
    expect(code, isNot(contains('SnappedPicture')));
  });

  test('a photo that keeps its own size inside a share-sized box is drawn as it is', () {
    final code = emit({'width': '100%', 'height': '80px', 'object-fit': 'none'});
    expect(code, isNot(contains('SnappedPicture')));
  });
}
