import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  group('Phase 6C-P2 — module-qualified component declarations & cross-screen isolation', () {
    test('Page.componentDeclaration resolves both module-qualified and bare keys without collision', () {
      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'components': {
          'ui/Badge.tsx#Badge': {
            'props': ['label'],
            'callbacks': <String>[],
            'source': 'ui/Badge.tsx',
            'defaults': {'label': 'UI'},
          },
          'admin/Badge.tsx#Badge': {
            'props': ['severity'],
            'callbacks': ['onDismiss'],
            'source': 'admin/Badge.tsx',
            'defaults': {'severity': 'high'},
          },
          'Header': {
            'props': ['title'],
            'callbacks': <String>[],
            'source': 'ui/Header.tsx',
          },
        },
        'root': {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [],
        },
      }, id: 'decl_lookup');

      final uiBadge = page.componentDeclaration('Badge', source: 'ui/Badge.tsx');
      final adminBadge = page.componentDeclaration('Badge', source: 'admin/Badge.tsx');
      final missingBadge = page.componentDeclaration('Badge', source: 'other/Badge.tsx');
      final header = page.componentDeclaration('Header', source: 'ui/Header.tsx');
      final wrongHeader = page.componentDeclaration('Header', source: 'admin/Header.tsx');

      expect(uiBadge?.props, ['label']);
      expect(uiBadge?.defaults, {'label': 'UI'});
      expect(adminBadge?.props, ['severity']);
      expect(adminBadge?.callbacks, ['onDismiss']);
      expect(missingBadge, isNull);
      expect(header?.props, ['title']);
      expect(wrongHeader, isNull);
    });

    test('same-named multi-shape components from different sourceModules are not falsely merged across screens', () {
      Map<String, dynamic> screenJson(
        String id,
        String src,
        String bg,
        String text, {
        bool extraPill = false,
      }) => {
        'viewport': {'width': 390, 'height': 844},
        'components': {
          'ui/Badge.tsx#Badge': {
            'props': ['label'],
            'callbacks': <String>[],
            'source': 'ui/Badge.tsx',
          },
          'admin/Badge.tsx#Badge': {
            'props': ['label'],
            'callbacks': <String>[],
            'source': 'admin/Badge.tsx',
          },
        },
        'root': {
          'id': 'root_$id',
          'tag': 'body',
          'style': {'display': 'block', 'width': '390px'},
          'children': [
            {
              'id': 'badge_$id',
              'tag': 'div',
              'component': {
                'name': 'Badge',
                'sourceModule': src,
                'props': {'label': text},
              },
              'style': {
                'display': 'flex',
                'flex-direction': 'row',
                'gap': '6px',
                'padding': '8px 12px',
                'background-color': bg,
                'border-radius': '8px',
              },
              'children': [
                {
                  'id': 'lbl_$id',
                  'tag': 'span',
                  'style': {'font-size': '14px', 'color': '#111827'},
                  'children': [
                    {'text': text},
                  ],
                },
                if (extraPill)
                  {
                    'id': 'dot_$id',
                    'tag': 'span',
                    'style': {'font-size': '12px', 'color': '#991b1b'},
                    'children': [
                      {'text': '!'},
                    ],
                  },
              ],
            },
          ],
        },
      };

      final p1 = Page.fromJson(screenJson('s1', 'ui/Badge.tsx', '#dbeafe', 'Info'), id: 's1');
      final p2 = Page.fromJson(screenJson('s2', 'admin/Badge.tsx', '#fee2e2', 'Alert', extraPill: true), id: 's2');

      final tmp = Directory.systemTemp.createTempSync('h2f_p6c_p2_');
      try {
        final emitted = emitPages([p1, p2], tmp.path, const Options(verifyIr: true));
        // Distinct sourceModules (`ui/Badge.tsx` vs `admin/Badge.tsx`) each appear on
        // only 1 screen, so neither `_promoteExplicitJsxComponents` nor
        // `_tryPromoteByComponentName` may merge them into a single `Badge`.
        expect(emitted.sources.keys.where((k) => k.contains('components')), isEmpty);
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });
  });
}
