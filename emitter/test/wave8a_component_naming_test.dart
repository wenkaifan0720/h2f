import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Map<String, Object?> _el(
  String id,
  Map<String, String> style, {
  String tag = 'div',
  String? name,
  Map<String, String>? attrs,
  Map<String, String>? text,
  String? svg,
  Map<String, Object?>? hook,
  List<Object> kids = const [],
}) => {
  'id': id,
  'tag': tag,
  'name': ?name,
  'attrs': ?attrs,
  'svg': ?svg,
  'hook': ?hook,
  'style': {'display': 'block', ...style},
  'text': ?text,
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

Page _page(String id, List<Object> kids) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': _el('body', {}, tag: 'body', kids: kids),
}, id: id);

const _textStyle = {
  'font-family': 'Inter',
  'font-size': '12px',
  'line-height': '16px',
  'color': 'rgb(20, 20, 20)',
};

const _svgA = '<svg viewBox="0 0 24 24" width="24" height="24"><circle cx="12" cy="12" r="9" fill="#111111"/></svg>';
const _svgB = '<svg viewBox="0 0 24 24" width="24" height="24"><rect x="4" y="4" width="16" height="16" fill="#111111"/></svg>';
const _svgC = '<svg viewBox="0 0 24 24" width="24" height="24"><path d="M4 12h16" stroke="#111111"/></svg>';

String _allComponentCode(Emitted emitted) => [
  for (final e in emitted.sources.entries)
    if (e.key == 'components.dart' || e.key.startsWith('components/')) e.value,
].join('\n');

void main() {
  group('Wave 8A cross-screen component & parameter naming', () {
    test('uses clean svg parameter name instead of svgAlt and role-based TabBarItem name', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w8a_tab_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      Map<String, Object?> tabItem(String id, String label, String svg) => _el(
        id,
        {
          'display': 'flex',
          'flex-direction': 'column',
          'align-items': 'center',
          'justify-content': 'center',
          'width': '72px',
          'height': '48px',
          'row-gap': '2px',
        },
        name: label,
        kids: [
          _el('${id}_svg', {'width': '22px', 'height': '22px'}, tag: 'svg', svg: svg),
          _el('${id}_txt', {}, tag: 'span', text: _textStyle, kids: [label]),
        ],
      );

      final bar0 = _page('__bar_0', [
        _el('row0', {'display': 'flex', 'flex-direction': 'row'}, kids: [
          tabItem('t0_a', 'Steep', _svgA),
          tabItem('t0_b', 'Journal', _svgB),
          tabItem('t0_c', 'Leaves', _svgC),
        ]),
      ]);
      final bar1 = _page('__bar_1', [
        _el('row1', {'display': 'flex', 'flex-direction': 'row'}, kids: [
          tabItem('t1_a', 'Journal', _svgB),
          tabItem('t1_b', 'Leaves', _svgC),
          tabItem('t1_c', 'Steep', _svgA),
        ]),
      ]);

      final emitted = emitPages(
        [bar0, bar1],
        tmp.path,
        const Options(splitStyles: true, splitComponents: true, foldRepeats: true),
      );
      final comps = _allComponentCode(emitted);
      expect(comps, contains('class TabBarItem'));
      expect(comps, isNot(contains('class Steep')));
      expect(comps, isNot(contains('svgAlt')));
      expect(comps, contains('required this.svg'));
    });

    test('uses role-based IconActionButton and clean size/icon params instead of BackButtonWidget/Alt', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w8a_btn_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      Map<String, Object?> iconBtn(String id, String layer, String iconName, int boxSize, int iconSize) => _el(
        id,
        {
          'display': 'flex',
          'flex-direction': 'row',
          'align-items': 'center',
          'justify-content': 'center',
          'box-sizing': 'border-box',
          'width': '${boxSize}px',
          'height': '${boxSize}px',
          'border-radius': '9999px',
          'background-color': 'rgb(240, 240, 240)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(220, 220, 220)',
          'border-right-width': '1px',
          'border-right-style': 'solid',
          'border-right-color': 'rgb(220, 220, 220)',
          'border-bottom-width': '1px',
          'border-bottom-style': 'solid',
          'border-bottom-color': 'rgb(220, 220, 220)',
          'border-left-width': '1px',
          'border-left-style': 'solid',
          'border-left-color': 'rgb(220, 220, 220)',
        },
        name: layer,
        kids: [
          _el(
            '${id}_inner',
            {
              'display': 'flex',
              'flex-direction': 'row',
              'align-items': 'center',
              'justify-content': 'center',
              'width': '${iconSize}px',
              'height': '${iconSize}px',
            },
            kids: [
              _el(
                '${id}_ic',
                {'display': 'inline-block', 'width': '${iconSize}px', 'height': '${iconSize}px'},
                tag: 'icon',
                attrs: {'name': iconName, 'size': '$iconSize'},
              ),
            ],
          ),
        ],
      );

      final p1 = _page('screen_a', [
        iconBtn('b1', 'Back Button', 'chevron_left', 40, 20),
        iconBtn('b2', 'Reset Button', 'refresh', 44, 22),
      ]);
      final p2 = _page('screen_b', [
        iconBtn('b3', 'Check Button', 'check', 36, 18),
        iconBtn('b4', 'Share Button', 'share', 48, 24),
      ]);

      final emitted = emitPages(
        [p1, p2],
        tmp.path,
        const Options(
          splitStyles: true,
          splitComponents: true,
          foldRepeats: true,
          reservedNames: {'icon'},
        ),
      );
      final comps = _allComponentCode(emitted);
      expect(comps, contains('class IconActionButton'), reason: 'sources=${emitted.sources}');
      expect(comps, isNot(contains('class BackButtonWidget')));
      expect(comps, isNot(contains('iconAlt')));
      expect(comps, isNot(contains('sizeAlt')));
      expect(comps, isNot(contains('heightAlt')));
    });
  });
}
