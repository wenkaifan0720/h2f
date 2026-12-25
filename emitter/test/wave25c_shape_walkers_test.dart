import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart' show CrossScreenFactorer;
import 'package:test/test.dart';

void main() {
  group('Wave 25C shape & merge exhaustive walkers', () {
    test('capturesAnyBinder tracks ForX indexBinder, countExpr, Cond.test, and scope-sensitive reuse', () {
      // Captures outer index binder via Param inside ForX.indexed body.
      final freeIdxParam = Call('Text', pos: [const Param('idx')]);
      expect(CrossScreenFactorer.capturesAnyBinderForTest(freeIdxParam, {'idx'}), isTrue);

      // Shadowed by ForX indexBinder (previously missed when only f.binder was tracked).
      final shadowedByIndex = ForX(
        'item',
        const Lit('items'),
        Call('Text', pos: [const Param('idx')]),
        indexBinder: 'idx',
      );
      expect(CrossScreenFactorer.capturesAnyBinderForTest(shadowedByIndex, {'idx'}), isFalse);

      // Free reference in ForX.countExpr (evaluated outside the loop scope).
      final freeInCount = ForX.indexed('i', 'outerCount', Call('Text', pos: [const Lit("'x'")]));
      expect(CrossScreenFactorer.capturesAnyBinderForTest(freeInCount, {'outerCount'}), isTrue);

      // Free reference in Cond.test (typed BoolParamTest and expression code).
      final freeInCondParam = Cond(const BoolParamTest('isOpen'), Call('SizedBox'));
      expect(CrossScreenFactorer.capturesAnyBinderForTest(freeInCondParam, {'isOpen'}), isTrue);
      final freeInCondExpr = Cond('rowIdx > 0', Call('SizedBox'));
      expect(CrossScreenFactorer.capturesAnyBinderForTest(freeInCondExpr, {'rowIdx'}), isTrue);

      // Shared DAG node: first reached inside shadowing Fn, second reached outside it.
      // Node-only `seen` memoization would wrongly skip the unshadowed second occurrence.
      final sharedLeaf = Call('Text', pos: [const Param('item')]);
      final sharedDag = Call('Column', named: {
        'children': ListX([
          Fn('item', sharedLeaf),
          sharedLeaf,
        ]),
      });
      expect(CrossScreenFactorer.capturesAnyBinderForTest(sharedDag, {'item'}), isTrue);

      // Only reached inside shadowing Fn: must NOT report capture.
      final fullyShadowed = Fn('item', sharedLeaf);
      expect(CrossScreenFactorer.capturesAnyBinderForTest(fullyShadowed, {'item'}), isFalse);
    });

    test('multi-screen cross-component SVG import and band-forked Cond/Ref lowering verify clean', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w25c_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      Map<String, dynamic> pageJson(String id, String label, String svgPath, {required bool mobileShow}) => {
        'id': id,
        'title': id,
        'width': 390,
        'height': 844,
        'bands': [0, 768],
        'root': {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'flex', 'flex-direction': 'column', 'gap': '12px', 'padding': '16px'},
          'kids': [
            {
              'id': 'card_a',
              'tag': 'div',
              'attrs': {'class': 'card'},
              'style': {
                'display': 'flex',
                'align-items': 'center',
                'gap': '8px',
                'padding': '12px',
                'background-color': 'rgb(245, 247, 255)',
              },
              'component': {'name': 'IconCard'},
              'kids': [
                {
                  'id': 'ico_a',
                  'tag': 'svg',
                  'attrs': {'width': '20', 'height': '20', 'viewBox': '0 0 20 20'},
                  'style': {'display': 'block', 'width': '20px', 'height': '20px'},
                  'svg': '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><path d="$svgPath" fill="#111"/></svg>',
                },
                {
                  'id': 'lbl_a',
                  'tag': 'span',
                  'style': {'display': 'block'},
                  'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(17, 24, 39)'},
                  'kids': [label],
                },
                {
                  'id': 'badge_a',
                  'tag': 'span',
                  'style': {'display': mobileShow ? 'block' : 'none'},
                  'ranges': [
                    {
                      'min': 768,
                      'style': {'display': 'block'},
                    },
                  ],
                  'text': {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(37, 99, 235)'},
                  'kids': ['NEW'],
                },
              ],
            },
          ],
        },
      };

      final p1 = Page.fromJson(pageJson('home', 'Overview', 'M2 2h16v16H2z', mobileShow: true), id: 'home');
      final p2 = Page.fromJson(pageJson('settings', 'Preferences', 'M4 4h12v12H4z', mobileShow: false), id: 'settings');
      final built = writePackage(
        [p1, p2],
        tmp.path,
        name: 'w25c_pkg',
        options: const Options(plain: true, verifyIr: true),
      );
      expect(built.emitted.emitters, hasLength(2));
      for (final e in built.emitted.emitters) {
        expect(e.render(), isNotEmpty);
      }
    });
  });
}
