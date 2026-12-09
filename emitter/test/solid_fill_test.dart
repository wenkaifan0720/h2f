import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('a rounded overflow edge clips the scaled child to the painted padding box', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'tag': 'div',
        'style': {'overflow-x': 'hidden', 'overflow-y': 'hidden', 'border-top-left-radius': '6px'},
        'children': [
          {'tag': 'div', 'style': {'transform': 'scale(.72)', 'background-color': 'red', 'height': '50px'}},
        ],
      },
    }, id: 'clip');
    final emitter = Emitter(page, Tokens(), options: const Options(referenceOnly: true))..lower();
    expect(emitter.render(), contains('SnappedClipRRect('));
    expect(emitter.stats.cssBox['SnappedClipRRect: the scaled child shares the rounded overflow edge of the background'], 1);
  });

  test('the background of a scaled subtree snaps before its transform', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'tag': 'div',
        'style': {'transform': 'scale(.72)', 'transform-origin': 'top left'},
        'children': [
          {'tag': 'div', 'style': {'height': '2px', 'background-color': 'red'}},
        ],
      },
    }, id: 'scale');
    expect((Emitter(page, Tokens(), options: const Options(referenceOnly: true))..lower()).render(), contains('beforeScale: true'));
  });

  test('a state-dependent scale starts with the unscaled background', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'stateIndex': {
        'e1:active': ['e1'],
      },
      'root': {
        'id': 'root',
        'tag': 'div',
        'children': [
          {
            'id': 'e1',
            'tag': 'button',
            'style': {'display': 'block', 'height': '20px', 'background-color': 'red'},
            'states': {
              'e1:active': {
                'style': {'transform': 'scale(.94)'},
              },
            },
          },
        ],
      },
    }, id: 'scaleState');
    final code = (Emitter(page, Tokens(), options: const Options(referenceOnly: true))..lower()).render();
    expect(code, contains('beforeScale: context.state(const {WidgetState.pressed: true, WidgetState.any: false,'));
  });

  test('an opaque rectangular background snaps both paint edges', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'root',
        'tag': 'div',
        'children': [
          {'id': 'band', 'tag': 'div', 'style': {'height': '10.75px', 'background-color': 'red'}},
        ],
      },
    }, id: 'band');
    expect((Emitter(page, Tokens(), options: const Options(referenceOnly: true))..lower()).render(), contains('SnappedBackground('));
  });

  test('a transformed ancestor keeps the fill at its fractional viewport offset', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'tag': 'div',
        'style': {'transform': 'translateY(-0.5px)'},
        'children': [
          {'tag': 'div', 'style': {'height': '1px', 'background-color': 'red'}},
        ],
      },
    }, id: 'rule');
    expect((Emitter(page, Tokens(), options: const Options(referenceOnly: true))..lower()).render(), isNot(contains('SnappedBackground(')));
  });

  test('a rounded fill keeps its long straight edges on the paint rectangle', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'tag': 'div',
        'style': {
          'width': '80px',
          'height': '20px',
          'border-top-left-radius': '4px',
          'background-image': 'linear-gradient(white, blue)',
        },
      },
    }, id: 'panel');
    expect((Emitter(page, Tokens(), options: const Options(referenceOnly: true))..lower()).render(), contains('SnappedBackground('));
  });
}
