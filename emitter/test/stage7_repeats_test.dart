/// Unit tests for Stage 7 source-derived components and contiguous repeat loops.
library;

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

String _emit(
  Map<String, dynamic> root, {
  Options options = const Options(sourceShapeOnly: true, states: false, foldRepeats: true),
}) {
  final page = Page.fromJson(
    {
      'viewport': {'width': 1200, 'height': 800},
      'fonts': const [],
      'root': root,
    },
    id: 'demo',
  );
  final tokens = Tokens();
  final em = Emitter(page, tokens, options: options);
  em.lower();
  em.render();
  tokens.frozen = true;
  return em.render();
}

void main() {
  group('Stage 7 source-derived components & repeat loops', () {
    test('extracts semantic cards and hoists typed const record list into collection-for', () {
      Map<String, dynamic> card(String id, String title, String desc) => _el(
        'article',
        id: id,
        attrs: const {'class': 'card'},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '16px',
          'padding-right': '16px',
          'padding-bottom': '16px',
          'padding-left': '16px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(220, 220, 220)',
        },
        kids: [
          _el(
            'h2',
            id: '${id}_h',
            style: const {'display': 'block'},
            text: const {'font-size': '20px', 'color': 'rgb(20, 20, 20)'},
            kids: [title],
          ),
          _el(
            'p',
            id: '${id}_p',
            style: const {'display': 'block'},
            text: const {'font-size': '14px', 'color': 'rgb(90, 90, 90)'},
            kids: [desc],
          ),
          _el(
            'p',
            id: '${id}_const',
            attrs: const {'class': 'cta'},
            style: const {'display': 'block'},
            text: const {'font-size': '14px', 'color': 'rgb(0, 80, 200)'},
            kids: const ['Read more'],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [
          card('c1', 'Alpha', 'First description'),
          card('c2', 'Beta', 'Second description'),
          card('c3', 'Gamma', 'Third description'),
        ],
      );

      final dart = _emit(root);

      expect(dart, contains('class _Card extends StatelessWidget'));
      expect(dart, contains('const _cards = <({String heading, String paragraph})>['));
      expect(dart, contains('for (final card in _cards)'));
      // Constant string 'Read more' stays literal, never turned into a widget parameter.
      expect(dart, contains("'Read more'"));
      expect(dart, isNot(contains('required this.cta')));
      // Zero Exit-4 violations: no numbered widgets or numbered params.
      expect(RegExp(r'\bclass\s+_[A-Za-z]+\d+\b').hasMatch(dart), isFalse);
      expect(RegExp(r'\b(?:final\s+\S+\s+|this\.)(?:text|item|box|child)\d+\b').hasMatch(dart), isFalse);
    });

    test('folds anonymous repeated siblings into inline collection-for without inventing class names', () {
      Map<String, dynamic> dayCell(String id, String label) => _el(
        'div',
        id: id,
        attrs: const {'class': 'flex items-center justify-center p-2'},
        style: const {
          'display': 'flex',
          'padding-top': '8px',
          'padding-right': '8px',
          'padding-bottom': '8px',
          'padding-left': '8px',
          'background-color': 'rgb(245, 245, 245)',
        },
        text: const {'font-size': '12px', 'color': 'rgb(30, 30, 30)'},
        kids: [label],
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'row'},
        kids: [
          dayCell('d1', 'Mon'),
          dayCell('d2', 'Tue'),
          dayCell('d3', 'Wed'),
          dayCell('d4', 'Thu'),
          dayCell('d5', 'Fri'),
        ],
      );

      final dart = _emit(root);

      expect(dart, contains("for (final text in const <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri',])"));
      // No invented private widget class for utility-only anonymous divs.
      expect(RegExp(r'\bclass\s+_').hasMatch(dart), isFalse);
    });

    test('folds identical repeated siblings into exact-count loop', () {
      Map<String, dynamic> dot(String id) => _el(
        'div',
        id: id,
        style: const {
          'display': 'block',
          'width': '8px',
          'height': '8px',
          'background-color': 'rgb(100, 100, 100)',
          'border-top-left-radius': '4px',
          'border-top-right-radius': '4px',
          'border-bottom-right-radius': '4px',
          'border-bottom-left-radius': '4px',
        },
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'row'},
        kids: [dot('dot1'), dot('dot2'), dot('dot3'), dot('dot4')],
      );

      final dart = _emit(root);
      expect(dart, contains('for (var i = 0; i < 4; i++)'));
    });

    test('declines numbered fallback names when ambiguous sibling text slots collide', () {
      Map<String, dynamic> ambiguous(String id, String a, String b) => _el(
        'article',
        id: id,
        attrs: const {'class': 'note'},
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [
          _el(
            'div',
            id: '${id}_1',
            style: const {'display': 'block'},
            text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
            kids: [a],
          ),
          _el(
            'div',
            id: '${id}_2',
            style: const {'display': 'block'},
            text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
            kids: [b],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [
          ambiguous('n1', 'First A', 'First B'),
          ambiguous('n2', 'Second A', 'Second B'),
        ],
      );

      final dart = _emit(root);
      // Zero numbered parameters (e.g. text2) or numbered widgets (_Note2).
      expect(RegExp(r'\b(?:final\s+\S+\s+|this\.)[a-z]+\d+\b').hasMatch(dart), isFalse);
      expect(RegExp(r'\bclass\s+_[A-Za-z]+\d+\b').hasMatch(dart), isFalse);
    });

    test('nested anonymous sibling loops never shadow inner loop binders', () {
      Map<String, dynamic> pill(String id, String label, String color) => _el(
        'div',
        id: id,
        attrs: const {'class': 'flex p-1'},
        style: {
          'display': 'flex',
          'padding-top': '4px',
          'padding-bottom': '4px',
          'background-color': color,
        },
        text: const {'font-size': '12px', 'color': 'rgb(0, 0, 0)'},
        kids: [label],
      );

      Map<String, dynamic> row(String id, String heading, List<(String, String)> pills) => _el(
        'div',
        id: id,
        attrs: const {'class': 'flex flex-col p-2'},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '8px',
          'padding-bottom': '8px',
          'background-color': 'rgb(255, 255, 255)',
        },
        kids: [
          _el(
            'h3',
            id: '${id}_h',
            style: const {'display': 'block'},
            text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
            kids: [heading],
          ),
          _el(
            'div',
            id: '${id}_row',
            style: const {'display': 'flex', 'flex-direction': 'row'},
            kids: [
              for (var k = 0; k < pills.length; k++) pill('${id}_p$k', pills[k].$1, pills[k].$2),
            ],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [
          row('r1', 'Group A', const [
            ('One', 'rgb(255, 0, 0)'),
            ('Two', 'rgb(0, 255, 0)'),
            ('Three', 'rgb(0, 0, 255)'),
          ]),
          row('r2', 'Group B', const [
            ('Four', 'rgb(255, 255, 0)'),
            ('Five', 'rgb(0, 255, 255)'),
            ('Six', 'rgb(255, 0, 255)'),
          ]),
        ],
      );

      final dart = _emit(root);
      // Each sibling row has its own inner `for (final item in ...)` loop; the
      // outer rows stay unnested so no outer `item` binder shadows an inner one.
      expect(dart, contains("'One'"));
      expect(dart, contains("'Four'"));
      expect(dart, contains("'Group A'"));
      expect(dart, contains("'Group B'"));
      expect(RegExp(r'for \(final item in ').allMatches(dart).length, 2);
      expect(dart, isNot(contains("heading: 'Group A'")));
    });

    test('repeat folding inside extracted widget preserves enclosing parameter on identical-in-first-instance sibling', () {
      Map<String, dynamic> star(String id, String glyph, String color) => _el(
        'span',
        id: id,
        style: const {'display': 'block', 'width': '16px', 'height': '16px'},
        text: {'font-size': '16px', 'color': color},
        kids: [glyph],
      );

      Map<String, dynamic> rating(String id, List<(String, String)> stars) => _el(
        'div',
        id: id,
        attrs: const {'class': 'stars'},
        style: const {'display': 'flex', 'flex-direction': 'row'},
        kids: [
          for (var i = 0; i < stars.length; i++) star('${id}_s$i', stars[i].$1, stars[i].$2),
        ],
      );

      const gold = 'rgb(226, 160, 50)';
      const gray = 'rgb(180, 180, 180)';
      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [
          rating('r1', const [
            ('star', gold),
            ('star', gold),
            ('star', gold),
            ('star', gold),
            ('star', gold),
          ]),
          rating('r2', const [
            ('star', gold),
            ('star', gold),
            ('star', gold),
            ('star', gold),
            ('star_outline', gray),
          ]),
        ],
      );

      final dart = _emit(root);
      expect(dart, contains('class _Stars extends StatelessWidget'));
      // Both the differing text and differing text style/color on the 5th star
      // must be passed in AND actively referenced inside _Stars.build().
      expect(dart, contains("'star_outline'"));
      expect(dart, contains('0xFFB4B4B4'));
      final defMatch = RegExp(r'class _Stars extends StatelessWidget[\s\S]*?\n\}').firstMatch(dart)!;
      final defCode = defMatch[0]!;
      final buildIdx = defCode.indexOf('Widget build(');
      final buildCode = defCode.substring(buildIdx);
      for (final m in RegExp(r'required this\.([A-Za-z_]\w*)').allMatches(defCode)) {
        final p = m[1]!;
        expect(
          RegExp(r'\b' + RegExp.escape(p) + r'\b').hasMatch(buildCode),
          isTrue,
          reason: 'Parameter `$p` of _Stars must be actively used inside build()',
        );
      }
    });

    test('single-use forced child never hijacks parameter of enclosing multi-use widget', () {
      Map<String, dynamic> card(String id, String title, String badgeColor, {String? innerLayer}) => _el(
        'article',
        id: id,
        attrs: const {'class': 'profile-card'},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'background-color': 'rgb(255, 255, 255)',
        },
        kids: [
          _el(
            'div',
            id: '${id}_wrap',
            attrs: innerLayer == null ? null : {'data-layer-name': innerLayer},
            style: const {
              'display': 'flex',
              'flex-direction': 'column',
              'padding-top': '8px',
              'padding-right': '8px',
              'padding-bottom': '8px',
              'padding-left': '8px',
              'border-top-width': '1px',
              'border-top-style': 'solid',
              'border-top-color': 'rgb(200, 200, 200)',
            },
            kids: [
              _el(
                'div',
                id: '${id}_badge',
                style: {
                  'display': 'flex',
                  'width': '48px',
                  'height': '48px',
                  'background-color': badgeColor,
                  'padding-top': '4px',
                  'padding-bottom': '4px',
                },
                kids: [
                  _el(
                    'span',
                    id: '${id}_t',
                    style: const {'display': 'block'},
                    text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                    kids: [title],
                  ),
                ],
              ),
            ],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'row'},
        kids: [
          card('c1', 'Alice', 'rgb(220, 40, 40)', innerLayer: 'HeroBadge'),
          card('c2', 'Bob', 'rgb(40, 120, 220)'),
        ],
      );

      final dart = _emit(root);
      expect(dart, contains("'Alice'"));
      expect(dart, contains("'Bob'"));
      expect(dart, contains('0xFFDC2828'));
      expect(dart, contains('0xFF2878DC'));
      // Every extracted widget parameter must be referenced in its own build().
      for (final defMatch in RegExp(r'class _\w+ extends StatelessWidget[\s\S]*?\n\}').allMatches(dart)) {
        final defCode = defMatch[0]!;
        final buildCode = defCode.substring(defCode.indexOf('Widget build('));
        for (final pm in RegExp(r'required this\.([A-Za-z_]\w*)').allMatches(defCode)) {
          expect(
            RegExp(r'\b' + RegExp.escape(pm[1]!) + r'\b').hasMatch(buildCode),
            isTrue,
            reason: 'Parameter `${pm[1]}` was hijacked in:\n$defCode',
          );
        }
      }
    });

    test('preserves external hover reads of every item folded into a collection-for record loop', () {
      Map<String, dynamic> legendRow(String id, String label, String value, String pct, String color) => {
        'id': id,
        'tag': 'li',
        'attrs': const {'class': 'ring-item'},
        'style': const {
          'display': 'flex',
          'flex-direction': 'row',
          'align-items': 'center',
          'padding-top': '8px',
          'padding-bottom': '8px',
          'padding-left': '10px',
          'padding-right': '10px',
          'background-color': 'rgba(0, 0, 0, 0)',
          'border-top-left-radius': '12px',
          'border-top-right-radius': '12px',
          'border-bottom-right-radius': '12px',
          'border-bottom-left-radius': '12px',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(227, 229, 235)',
        },
        'states': {
          '$id:hover': {
            'style': const {'background-color': 'rgb(244, 245, 248)'},
          },
        },
        'children': [
          {
            'id': '${id}_dot',
            'tag': 'span',
            'style': {
              'display': 'block',
              'width': '10px',
              'height': '30px',
              'background-color': color,
              'border-top-left-radius': '5px',
              'border-top-right-radius': '5px',
              'border-bottom-right-radius': '5px',
              'border-bottom-left-radius': '5px',
            },
          },
          {
            'id': '${id}_info',
            'tag': 'div',
            'style': const {'display': 'flex', 'flex-direction': 'column', 'padding-left': '12px'},
            'children': [
              {
                'id': '${id}_lbl',
                'tag': 'span',
                'style': const {'display': 'block'},
                'text': const {'font-size': '13px', 'color': 'rgb(78, 85, 100)'},
                'children': [{'text': label}],
              },
              {
                'id': '${id}_val',
                'tag': 'span',
                'style': const {'display': 'block'},
                'text': const {'font-size': '18px', 'font-weight': '700', 'color': 'rgb(20, 20, 24)'},
                'children': [{'text': value}],
              },
            ],
          },
          {
            'id': '${id}_pct',
            'tag': 'span',
            'style': const {'display': 'block', 'margin-left': 'auto'},
            'text': const {'font-size': '14px', 'font-weight': '700', 'color': 'rgb(20, 20, 24)'},
            'children': [{'text': pct}],
          },
        ],
      };

      const baseSvg = '<svg viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg"><circle cx="50" cy="50" r="40" stroke="#e11d48" stroke-width="8" fill="none"/><circle cx="50" cy="50" r="28" stroke="#3f9b0b" stroke-width="8" fill="none"/><circle cx="50" cy="50" r="16" stroke="#0284c7" stroke-width="8" fill="none"/></svg>';
      const hover1Svg = '<svg viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg"><circle cx="50" cy="50" r="40" stroke="#e11d48" stroke-width="8" fill="none"/><circle cx="50" cy="50" r="28" stroke="#3f9b0b" stroke-width="8" fill="none" opacity="0.35"/><circle cx="50" cy="50" r="16" stroke="#0284c7" stroke-width="8" fill="none" opacity="0.35"/></svg>';
      const hover2Svg = '<svg viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg"><circle cx="50" cy="50" r="40" stroke="#e11d48" stroke-width="8" fill="none" opacity="0.35"/><circle cx="50" cy="50" r="28" stroke="#3f9b0b" stroke-width="8" fill="none"/><circle cx="50" cy="50" r="16" stroke="#0284c7" stroke-width="8" fill="none" opacity="0.35"/></svg>';
      const hover3Svg = '<svg viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg"><circle cx="50" cy="50" r="40" stroke="#e11d48" stroke-width="8" fill="none" opacity="0.35"/><circle cx="50" cy="50" r="28" stroke="#3f9b0b" stroke-width="8" fill="none" opacity="0.35"/><circle cx="50" cy="50" r="16" stroke="#0284c7" stroke-width="8" fill="none"/></svg>';

      final page = Page.fromJson(
        {
          'viewport': {'width': 800, 'height': 600},
          'fonts': const [],
          'stateIndex': {
            'r1:hover': ['rings', 'r1'],
            'r2:hover': ['rings', 'r2'],
            'r3:hover': ['rings', 'r3'],
          },
          'root': {
            'id': 'root',
            'tag': 'body',
            'style': const {'display': 'flex', 'flex-direction': 'row'},
            'children': [
              {
                'id': 'rings',
                'tag': 'svg',
                'style': const {'display': 'block', 'width': '100px', 'height': '100px'},
                'svg': baseSvg,
                'states': {
                  'r1:hover': {'svg': hover1Svg},
                  'r2:hover': {'svg': hover2Svg},
                  'r3:hover': {'svg': hover3Svg},
                },
              },
              {
                'id': 'legend',
                'tag': 'div',
                'style': const {'display': 'flex', 'flex-direction': 'column'},
                'children': [
                  legendRow('r1', 'Move', '486 kcal', '78%', 'rgb(225, 29, 72)'),
                  legendRow('r2', 'Exercise', '32 min', '71%', 'rgb(63, 155, 11)'),
                  legendRow('r3', 'Stand', '9 hrs', '75%', 'rgb(2, 132, 199)'),
                ],
              },
            ],
          },
        },
        id: 'rings_demo',
      );
      final tokens = Tokens();
      final em = Emitter(page, tokens, options: const Options(plain: true, states: true, names: true, foldRepeats: true));
      em.lower();
      em.render();
      tokens.frozen = true;
      final dart = em.render();

      // The 3 legend rows fold into a collection-for loop, AND all 3 owners must
      // still have live hover notifiers wired to the sibling SVG's ListenableBuilder.
      expect(dart, contains('for (final '));
      expect(RegExp(r'ValueNotifier<bool>').allMatches(dart).length, greaterThanOrEqualTo(3));
      expect(dart, contains('Listenable.merge(['));
      expect(RegExp(r'opacity="0\.35"').allMatches(dart).length, greaterThanOrEqualTo(6));
    });
  });
}
