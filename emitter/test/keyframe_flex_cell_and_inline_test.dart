import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('keyframes on non-wrap-safe FlexCell children lower via builder closures with unique params', () {
    Map<String, Object> bar(String id, String delay) => {
      'id': id,
      'tag': 'span',
      'style': {
        'display': 'block',
        'width': '2px',
        'height': '40%',
        'background-color': 'rgb(194, 89, 26)',
        'animation-name': 'eq',
        'animation-duration': '0.9s',
        'animation-delay': delay,
        'animation-iteration-count': 'infinite',
      },
      'children': const <Object>[],
    };

    final page = Page.fromJson({
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {
          'display': 'flex',
          'align-items': 'flex-end',
          'height': '14px',
          'gap': '2px',
        },
        'children': [bar('b1', '0s'), bar('b2', '0.25s')],
      },
      'keyframes': {
        'eq': [
          {'offset': 0, 'style': {'height': '30%'}},
          {'offset': 0.5, 'style': {'height': '100%'}},
          {'offset': 1, 'style': {'height': '30%'}},
        ],
      },
    }, id: 'meter');

    final dart = (Emitter(page, Tokens())..lower()).render();
    expect(dart, isNot(contains('context.keyframes(')));
    expect(dart, contains('required this.builder'));
    expect(dart, contains('(context, kf1)'));
    expect(dart, contains('(context, kf2)'));
    expect(dart, contains('FlexCell('));
  });

  test('_inlineTrivialSingleUseDefs keeps extracted widgets called from @keyframes AnimState bodies', () {
    Map<String, Object> subtitle(String id, String label) => {
      'id': id,
      'tag': 'p',
      'attrs': {'class': 'sub-line'},
      'style': {
        'display': 'block',
        'font-size': '13px',
        'color': 'rgb(107, 101, 94)',
        'margin-top': '6px',
      },
      'children': [
        {'text': label},
      ],
    };

    final page = Page.fromJson({
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          // One static occurrence in root
          subtitle('s0', 'Static line'),
          // Animated wrapper whose AnimState calls the same shared widget
          {
            'id': 'card',
            'tag': 'div',
            'style': {
              'display': 'block',
              'opacity': '1',
              'animation-name': 'fade',
              'animation-duration': '0.4s',
              'animation-iteration-count': '1',
            },
            'children': [
              subtitle('s1', 'Animated line A'),
              subtitle('s2', 'Animated line B'),
            ],
          },
        ],
      },
      'keyframes': {
        'fade': [
          {'offset': 0, 'style': {'opacity': '0'}},
          {'offset': 1, 'style': {'opacity': '1'}},
        ],
      },
    }, id: 'anim_def');

    final dart = (Emitter(page, Tokens())..lower()).render();
    expect(dart, isNot(contains('context.keyframes(')));
    // Every private widget constructor called anywhere in the file must have a matching class declaration.
    final declared = RegExp(r'class (_\w+) extends').allMatches(dart).map((m) => m[1]!).toSet();
    final called = RegExp(r'\b(_[A-Z][A-Za-z0-9]*)\(').allMatches(dart).map((m) => m[1]!).toSet();
    for (final c in called) {
      if (c.endsWith('State')) continue;
      expect(declared, contains(c), reason: 'Dangling call to $c with no class declaration');
    }
  });

  test('dark-mode hidden card does not leak light colors into descendant text', () {
    final page = Page.fromJson({
      'stateIndex': {
        'scheme:dark': ['title1', 'title2'],
        'r2:checked': ['card1'],
        'scheme:dark r2:checked': ['card1'],
      },
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'r1',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'cat', 'checked': ''},
            'style': {'display': 'none'},
            'children': const <Object>[],
          },
          {
            'id': 'r2',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'cat'},
            'style': {'display': 'none'},
            'children': const <Object>[],
          },
          {
            'id': 'card1',
            'tag': 'div',
            'style': {'display': 'block'},
            'states': {
              'r2:checked': {'style': {'display': 'none'}},
            },
            'children': [
              {
                'id': 'title1',
                'tag': 'h3',
                'style': {'display': 'block'},
                'text': {'color': 'rgb(26, 22, 19)', 'font-size': '20px'},
                'states': {
                  'scheme:dark': {'text': {'color': 'rgb(245, 240, 232)'}},
                },
                'children': [{'text': 'Casa Dolomia'}],
              },
            ],
          },
        ],
      },
    }, id: 'dark_hidden');

    final dart = (Emitter(page, Tokens())..lower()).render();
    // Title color must depend ONLY on context.isDark, never reverting to light color on (isDark && r2:checked).
    expect(dart, contains('Color(0xFFF5F0E8)'));
    expect(dart, isNot(contains('context.isDark &&')));
  });

  test('initially-checked radio initId:not(:checked) display:none hides default InlineFlow span on sibling radio', () {
    final page = Page.fromJson({
      'stateIndex': {
        'eq1:checked': ['rflat'],
        'eq2:not(:checked)': ['rwarm'],
        'eq3:checked': ['rnight'],
      },
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'eq1',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'eq'},
            'style': {'display': 'none'},
            'children': const <Object>[],
          },
          {
            'id': 'eq2',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'eq', 'checked': ''},
            'style': {'display': 'none'},
            'children': const <Object>[],
          },
          {
            'id': 'eq3',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'eq'},
            'style': {'display': 'none'},
            'children': const <Object>[],
          },
          {
            'id': 'readout',
            'tag': 'p',
            'style': {'display': 'block'},
            'children': [
              {
                'id': 'rflat',
                'tag': 'span',
                'style': {'display': 'none'},
                'states': {
                  'eq1:checked': {'style': {'display': 'inline'}},
                },
                'children': [{'text': 'FLAT'}],
              },
              {
                'id': 'rwarm',
                'tag': 'span',
                'style': {'display': 'inline'},
                'states': {
                  'eq2:not(:checked)': {'style': {'display': 'none'}},
                },
                'children': [{'text': 'WARM'}],
              },
              {
                'id': 'rnight',
                'tag': 'span',
                'style': {'display': 'none'},
                'states': {
                  'eq3:checked': {'style': {'display': 'inline'}},
                },
                'children': [{'text': 'NIGHT'}],
              },
            ],
          },
        ],
      },
    }, id: 'radio_inline');

    final dart = (Emitter(page, Tokens())..lower()).render();
    // Each branch renders strictly ONE readout span (never FLAT+WARM or NIGHT+WARM together).
    expect(dart, contains("children: [InlineBox(children: [InlineText('FLAT')])]"));
    expect(dart, contains("children: [InlineBox(children: [InlineText('WARM')])]"));
    expect(dart, contains("children: [InlineBox(children: [InlineText('NIGHT')])]"));
  });
}
