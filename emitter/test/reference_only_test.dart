import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String _emit(Map<String, dynamic> pageJson, Options opts) {
  final page = Page.fromJson(pageJson, id: 'case_page');
  final tokens = Tokens();
  final emitter = Emitter(page, tokens, options: opts);
  emitter.lower();
  emitter.render();
  tokens.frozen = true;
  return emitter.render();
}

void main() {
  test('referenceOnly lowers -webkit-line-clamp via InlineFlow(maxLines: ...) and disables shortcuts', () {
    final json = <String, dynamic>{
      'format': 'h2f.page/2',
      'source': 'inline-clamp.html',
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column'},
        'children': [
          {
            'id': 'e1',
            'tag': 'p',
            'style': {
              'display': '-webkit-box',
              '-webkit-box-orient': 'vertical',
              '-webkit-line-clamp': '2',
              'overflow': 'hidden',
            },
            'text': {
              'font-family': 'Helvetica',
              'font-size': '12px',
              'line-height': '19.5px',
              'color': 'rgb(0, 0, 0)',
              'white-space': 'normal',
            },
            'children': [
              {'text': 'Long clamped description text that wraps across more than two lines'},
            ],
          },
          {
            'id': 'e2',
            'tag': 'div',
            'style': {
              'display': 'block',
              'position': 'absolute',
              'top': '50%',
              'transform': 'translateY(-50%)',
              'height': '1px',
              'background-color': 'rgb(10, 20, 30)',
            },
            'children': [],
          },
        ],
      },
    };

    final code = _emit(json, const Options(referenceOnly: true, plain: false));
    expect(code, contains('InlineFlow('));
    expect(code, contains('maxLines: 2'));
    expect(code, contains('FlexLine('));
    // Independently translated 1px bar MUST NOT be forced into SnappedBackground (preserves transform.canSnap).
    expect(code, contains('DecoratedBox('));
    expect(code, isNot(contains('SnappedBackground(')));
  });

  test('fillFrame option controls whether a marked fixed frame stretches to viewport (Decision 10)', () {
    final json = <String, dynamic>{
      'format': 'h2f.page/2',
      'source': 'fixed-frame.html',
      'viewport': {'width': 390, 'height': 844},
      'frame': 'e0',
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px', 'height': '844px', 'background-color': 'rgb(255, 255, 255)'},
        'children': [],
      },
    };

    final asWritten = _emit(json, const Options(referenceOnly: true, plain: false, fillFrame: false));
    final stretched = _emit(json, const Options(referenceOnly: true, plain: false, fillFrame: true));
    // As written keeps explicit width: 390; stretched fills the device viewport instead of pinning 390.
    expect(asWritten, contains('390'));
    expect(asWritten != stretched, isTrue);
  });
}
