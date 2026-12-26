import 'package:h2f/h2f.dart';
import 'package:h2f/src/emitter.dart' show CachedLoweringForTest;
import 'package:test/test.dart';

import 'fuzz_search_support.dart';

void main() {
  group('Phase 6C-P1 — fuzz shrinker failure-signature matching', () {
    test('EmitFailureSignature matches same error+frame despite generated symbol numbers and rejects different crashes', () {
      const st1 = '''
#0      _PureStates._eliminateCssStates (package:h2f/src/pure_states.dart:3375:7)
#1      Emitter.lower (package:h2f/src/emitter.dart:512:5)
''';
      const st2 = '''
#0      _PureStates._eliminateCssStates (package:h2f/src/pure_states.dart:3375:7)
#1      Emitter.lower (package:h2f/src/emitter.dart:512:5)
''';
      const stOther = '''
#0      Page.fromJson (package:h2f/src/page.dart:42:9)
''';

      final sig = EmitFailureSignature.capture(
        StateError('Rewriting _Badge12 lost the substitution for mono'),
        StackTrace.fromString(st1),
      );

      // Same failure with renamed generated symbol matches.
      expect(
        sig.matches(
          StateError('Rewriting _Badge99 lost the substitution for mono'),
          StackTrace.fromString(st2),
        ),
        isTrue,
      );

      // Unrelated FormatException or RangeError from malformed shrunk input is rejected.
      expect(
        sig.matches(
          const FormatException('Unexpected end of input'),
          StackTrace.fromString(stOther),
        ),
        isFalse,
      );
      expect(
        sig.matches(
          StateError('Completely different failure'),
          StackTrace.fromString(st2),
        ),
        isFalse,
      );
      expect(
        sig.matches(
          StateError('Rewriting _Badge99 lost the substitution for mono'),
          StackTrace.fromString(stOther),
        ),
        isFalse,
      );
    });

    test('AnalyzeFailureSignature matches original diagnostic code and rejects unrelated analyzer errors', () {
      const originalOut = '''
Analyzing fuzz_search_pkg...
  error • Undefined name '_open'. • lib/screens/p0.dart:42:17 • undefined_identifier
  warning • Unused local variable 'x'. • lib/screens/p0.dart:50:11 • unused_local_variable
2 issues found.
''';
      final sig = AnalyzeFailureSignature.parse(originalOut);
      expect(sig.codes, containsAll(['undefined_identifier', 'unused_local_variable']));

      // Same diagnostic code at a different line (dash format too) matches.
      const matchingDashOut = '''
Analyzing fuzz_search_pkg...
  error - lib/screens/p0.dart:11:9 - Undefined name '_open'. - undefined_identifier
1 issue found.
''';
      expect(sig.matches(matchingDashOut), isTrue);

      // Unrelated diagnostic code is rejected.
      const unrelatedOut = '''
Analyzing fuzz_search_pkg...
  error • The argument type 'int' can't be assigned to 'String'. • lib/screens/p0.dart:5:5 • argument_type_not_assignable
1 issue found.
''';
      expect(sig.matches(unrelatedOut), isFalse);
    });

    test('LiveFailureSignature matches same screen/config/category and rejects mismatched failures', () {
      const failure = LiveOverflowFailure(
        screenId: 'p0',
        width: 390,
        height: 844,
        scale: 1.5,
        message: 'A RenderFlex overflowed by 12.4 pixels on the right.',
      );
      final sig = LiveFailureSignature.fromFailure(failure);

      // Shrunk candidate still overflows by a smaller amount at the same config -> matches.
      const shrunkOverflow = 'FUZZ_FAIL|p0|390x844|1.5x|A RenderFlex overflowed by 3.1 pixels on the right.\n';
      expect(sig.matchesOutput(shrunkOverflow), isTrue);

      // Different failure kind (Positioned assertion instead of overflow) -> rejected.
      const wrongKind = 'FUZZ_FAIL|p0|390x844|1.5x|Positioned widget assertion failed\n';
      expect(sig.matchesOutput(wrongKind), isFalse);

      // Different screen or config -> rejected.
      const wrongScreen = 'FUZZ_FAIL|p1|390x844|1.5x|A RenderFlex overflowed by 3.1 pixels on the right.\n';
      expect(sig.matchesOutput(wrongScreen), isFalse);
    });
  });

  group('Phase 6C-P1 — box cache fractional slot room precision', () {
    test('sub-pixel slot room differences (0.5px) do not collide in _BoxCache across state variants', () {
      // Two flex rows with fractional widths (100.4px vs 100.9px) that
      // previously floored to the same 16-bit integer (100) in `_slotsOf`,
      // causing the hover variant to reuse the wrong slot room.
      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'root': {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block', 'width': '390px'},
          'children': [
            {
              'id': 'row',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-direction': 'row', 'width': '100.4px'},
              'states': {
                'row:hover': {
                  'style': {'width': '100.9px'},
                },
              },
              'children': [
                {
                  'id': 'child',
                  'tag': 'div',
                  'style': {'flex': '1 1 0%', 'min-width': '0px', 'height': '20px'},
                  'children': [
                    {'text': 'Fractional slot test label'},
                  ],
                },
              ],
            },
          ],
        },
        'stateIndex': {
          'row:hover': ['row'],
        },
      }, id: 'slot_precision');

      final code = (Emitter(page, Tokens(), options: const Options(states: true))..lower()).render();
      expect(code, contains('100.4'));
      expect(code, contains('100.9'));
    });

    test('fractional slot room precision is preserved across _slotsOf and _restoreSlots', () {
      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'root': {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block', 'width': '390px'},
          'children': [
            {
              'id': 'item',
              'tag': 'div',
              'style': {'display': 'block', 'width': '100px', 'height': '20px'},
              'children': [],
            },
          ],
        },
      }, id: 'slot_roundtrip');

      final emitter = Emitter(page, Tokens());
      final item = page.root.elementKids.single;
      final a = emitter.slotRoomKeyForTest(item, any: 100.4, own: 40.25);
      final b = emitter.slotRoomKeyForTest(item, any: 100.9, own: 40.75);
      expect(a, isNot(equals(b)));

      final restoredA = emitter.restoreSlotRoomForTest(item, a);
      final restoredB = emitter.restoreSlotRoomForTest(item, b);
      expect(restoredA, equals((any: 100.4, own: 40.25)));
      expect(restoredB, equals((any: 100.9, own: 40.75)));
    });
  });
}
