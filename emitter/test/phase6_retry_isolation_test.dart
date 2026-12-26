import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Map<String, dynamic> _cardPageJson(String id, String title, String subtitle) => {
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root_$id',
    'tag': 'body',
    'style': {'display': 'block', 'width': '390px', 'font-size': '16px'},
    'children': [
      {
        'id': 'card_$id',
        'tag': 'div',
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'gap': '8px',
          'padding': '16px',
          'margin': '12px',
          'background-color': '#ffffff',
          'border': '1px solid #e5e7eb',
          'border-radius': '12px',
          'width': '24ch',
        },
        'children': [
          {
            'id': 'title_$id',
            'tag': 'h2',
            'style': {'font-size': '18px', 'font-weight': '700', 'color': '#111827'},
            'children': [
              {'text': title},
            ],
          },
          {
            'id': 'sub_$id',
            'tag': 'p',
            'style': {'font-size': '14px', 'color': '#4b5563'},
            'children': [
              {'text': subtitle},
            ],
          },
        ],
      },
    ],
  },
};

void main() {
  group('Phase 6C-P3 — Page.clone & promotion-retry isolation', () {
    test('Page.clone isolates base style mutations from earlier lowering passes', () {
      final orig = Page.fromJson(_cardPageJson('a', 'Hello', 'World'), id: 'a');
      final cloned = orig.clone();
      final origCard = orig.root.elementKids.single;
      final clonedCard = cloned.root.elementKids.single;

      origCard.style['width'] = '999px';
      expect(clonedCard.style['width'], '24ch');
      expect(identical(origCard, clonedCard), isFalse);
      expect(identical(origCard.style, clonedCard.style), isFalse);
    });

    test('rejected promotion retry uses pristine cloned pages, records diagnostics, and matches fresh unpromoted output', () {
      final tmpRetry = Directory.systemTemp.createTempSync('h2f_p6c_p3_retry_');
      final tmpFresh = Directory.systemTemp.createTempSync('h2f_p6c_p3_fresh_');
      try {
        final p1 = Page.fromJson(_cardPageJson('s1', 'Overview', 'Daily summary'), id: 's1');
        final p2 = Page.fromJson(_cardPageJson('s2', 'Settings', 'Account preferences'), id: 's2');

        // 1. Fresh baseline without shared-component promotion (single-screen equivalence via same pages).
        // Verify first that multi-screen emission actually creates `components.dart` on this input.
        final baselineDir = Directory.systemTemp.createTempSync('h2f_p6c_p3_base_');
        try {
          final promoted = emitPages([p1.clone(), p2.clone()], baselineDir.path, const Options(verifyIr: true));
          expect(promoted.sources.keys, contains('components.dart'));
          expect(promoted.promotionRetried, isFalse);
          expect(promoted.diagnostics, isEmpty);
        } finally {
          baselineDir.deleteSync(recursive: true);
        }

        // 2. Non-strict retry when shared `components.dart` fails IR verification.
        var attempts = 0;
        final retried = withIrVerifierForTest(
          (emitted) {
            attempts++;
            if (attempts == 1 && emitted.sources.containsKey('components.dart')) {
              return const [
                IrViolation('I5', 'components.dart Card', 'synthetic shared component violation'),
              ];
            }
            return verifyEmitterInvariants(emitted);
          },
          () => emitPages([p1, p2], tmpRetry.path, const Options(verifyIr: true)),
        );

        expect(attempts, 2);
        expect(retried.promotionRetried, isTrue);
        expect(retried.diagnostics.single, contains('synthetic shared component violation'));
        expect(retried.sources.keys, isNot(contains('components.dart')));
        expect(File('${tmpRetry.path}/components.dart').existsSync(), isFalse);

        // 3. Compare against a fresh unpromoted retry starting from unmutated Pages.
        final fresh = withIrVerifierForTest(
          (emitted) {
            if (emitted.sources.containsKey('components.dart')) {
              return const [IrViolation('I5', 'components.dart Card', 'force unpromoted')];
            }
            return verifyEmitterInvariants(emitted);
          },
          () => emitPages(
            [
              Page.fromJson(_cardPageJson('s1', 'Overview', 'Daily summary'), id: 's1'),
              Page.fromJson(_cardPageJson('s2', 'Settings', 'Account preferences'), id: 's2'),
            ],
            tmpFresh.path,
            const Options(verifyIr: true),
          ),
        );
        expect(retried.sources, equals(fresh.sources));

        // 4. Strict mode refuses retry and throws IrInvariantError immediately.
        expect(
          () => withStrictIrVerification(
            () => withIrVerifierForTest(
              (emitted) => const [
                IrViolation('I5', 'components.dart Card', 'strict violation'),
              ],
              () => emitPages(
                [
                  Page.fromJson(_cardPageJson('s1', 'Overview', 'Daily summary'), id: 's1'),
                  Page.fromJson(_cardPageJson('s2', 'Settings', 'Account preferences'), id: 's2'),
                ],
                tmpFresh.path,
                const Options(verifyIr: true),
              ),
            ),
          ),
          throwsA(isA<IrInvariantError>()),
        );
      } finally {
        tmpRetry.deleteSync(recursive: true);
        tmpFresh.deleteSync(recursive: true);
      }
    });
  });
}
