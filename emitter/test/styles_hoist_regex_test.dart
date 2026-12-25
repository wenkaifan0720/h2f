import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Map<String, dynamic> _el(
  String id,
  Map<String, String> style, {
  List<dynamic> kids = const [],
  Map<String, Map<String, String>>? states,
}) => {
  'tag': 'div',
  'id': id,
  'style': style,
  if (states != null) 'states': {for (final e in states.entries) e.key: {'style': e.value}},
  'children': kids,
};

Page _makePage(String id) => Page.fromJson({
  'id': id,
  'viewport': {'w': 390, 'h': 844},
  'root': _el(
    'root',
    {
      'display': 'flex',
      'flex-direction': 'column',
      'width': '390px',
      'background-color': 'rgb(248, 250, 252)',
    },
    kids: [
      for (var i = 0; i < 4; i++)
        _el(
          'uniform_$i',
          {
            'display': 'block',
            'width': '240px',
            'height': '44px',
            'background-color': 'rgb(${240 - i * 10}, ${240 - i * 10}, 255)',
            if (i == 1) 'border-radius': '8px',
            if (i == 2) 'background-image': 'linear-gradient(90deg, rgb(220, 230, 255), rgb(240, 245, 255))',
            if (i == 3) 'border-radius': '999px',
            'border-top-width': '2px',
            'border-top-style': 'solid',
            'border-top-color': 'rgb(203, 213, 225)',
            'border-right-width': '2px',
            'border-right-style': 'solid',
            'border-right-color': 'rgb(203, 213, 225)',
            'border-bottom-width': '2px',
            'border-bottom-style': 'solid',
            'border-bottom-color': 'rgb(203, 213, 225)',
            'border-left-width': '2px',
            'border-left-style': 'solid',
            'border-left-color': 'rgb(203, 213, 225)',
            'box-shadow': '0px 4px 12px 0px rgba(15, 23, 42, 0.12)',
          },
          kids: [
            {'text': 'Card $i'},
          ],
        ),
      _el(
        'nested_sides_and_shadows',
        {
          'display': 'block',
          'width': '320px',
          'height': '80px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '2px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(17, 24, 39)',
          'border-right-width': '1px',
          'border-right-style': 'solid',
          'border-right-color': 'rgb(100, 116, 139)',
          'border-bottom-width': '3px',
          'border-bottom-style': 'solid',
          'border-bottom-color': 'rgb(37, 99, 235)',
          'border-left-width': '4px',
          'border-left-style': 'solid',
          'border-left-color': 'rgb(16, 185, 129)',
          'box-shadow': '0px 4px 12px 0px rgba(15, 23, 42, 0.14), 0px 1px 3px 0px rgba(15, 23, 42, 0.08)',
        },
        states: {
          'scheme:dark': {
            'background-color': 'rgb(15, 23, 42)',
            'border-top-color': 'rgb(148, 163, 184)',
            'border-right-color': 'rgb(71, 85, 105)',
            'border-bottom-color': 'rgb(96, 165, 250)',
            'border-left-color': 'rgb(52, 211, 153)',
            'box-shadow': '0px 8px 24px 0px rgba(0, 0, 0, 0.45), 0px 2px 6px 0px rgba(30, 41, 59, 0.35)',
          },
        },
        kids: [
          {'text': 'Nested border & multi-layer shadow'},
        ],
      ),
    ],
  ),
}, id: id);

void main() {
  test('style literal hoisting is linear-time on nested Border and BoxShadow expressions', () {
    // Regression test for O(2^n) backtracking in borderRx / shadowRx when a
    // style declaration has 2+ levels of nested parens (e.g. Border(top:
    // BorderSide(color: Color(...)), bottom: BorderSide(color: ...)) or
    // multi-layer BoxShadow with nested calls).
    final tmp = Directory.systemTemp.createTempSync('h2f_styles_regex_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    // Warm up JIT / analyzer parser once so timing reflects steady-state work.
    emitPages(
      [_makePage('warm_a')],
      '${tmp.path}/warm',
      const Options(plain: true, states: true, splitStyles: true, verifyIr: true),
    );

    final sw = Stopwatch()..start();
    emitPages(
      [_makePage('screen_a'), _makePage('screen_b')],
      '${tmp.path}/run',
      const Options(plain: true, states: true, splitStyles: true, verifyIr: true),
    );
    sw.stop();

    expect(sw.elapsedMilliseconds, lessThan(10000));
    final dartFiles = Directory('${tmp.path}/run')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(dartFiles, isNotEmpty);
    final allCode = dartFiles.map((f) => f.readAsStringSync()).join('\n');
    expect(allCode, contains('Border('));
    expect(allCode, contains('BoxShadow('));
    // Valid repeated constant shadows are still hoisted cleanly.
    expect(allCode, contains('const _shadow'));
  });
}
