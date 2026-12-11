import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('Band preserves responsive attrs.src and natural size across width bands', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'r',
        'tag': 'div',
        'style': {'display': 'block', 'width': '100%'},
        'children': [
          {
            'id': 'hero',
            'tag': 'img',
            'attrs': {'src': 'picture:mobile_crop'},
            'natural': {'width': 390, 'height': 600},
            'style': {'display': 'block', 'width': '100%', 'object-fit': 'cover'},
            'ranges': [
              {
                'min': 0,
                'max': 767,
                'style': {'height': '400px'},
              },
              {
                'min': 768,
                'max': null,
                'style': {'height': '500px'},
                'attrs': {'src': 'picture:desktop_wide'},
                'natural': {'width': 1600, 'height': 900},
              },
            ],
            'children': const [],
          },
        ],
      },
    }, id: 'hero_resp');

    expect(page.pictures['mobile_crop'], equals((390.0, 600.0)));
    expect(page.pictures['desktop_wide'], equals((1600.0, 900.0)));

    final atMobile = page.root.atWidth(390, null).elementKids.single;
    final atDesktop = page.root.atWidth(1024, null).elementKids.single;
    expect(atMobile.attrs['src'], equals('picture:mobile_crop'));
    expect(atMobile.natural, equals((390.0, 600.0)));
    expect(atDesktop.attrs['src'], equals('picture:desktop_wide'));
    expect(atDesktop.natural, equals((1600.0, 900.0)));

    final tmp = Directory.systemTemp.createTempSync('h2f_band_attrs_');
    try {
      emitPages([page], tmp.path, const Options(plain: true));
      final dart = File('${tmp.path}/hero_resp.dart').readAsStringSync();
      expect(dart, contains('mobile_crop'));
      expect(dart, contains('desktop_wide'));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('Native IR slotExpr and slotLoop lower directly without sentinel strings or const bugs', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'bar',
        'tag': 'div',
        'name': 'Tab bar',
        'style': {
          'display': 'flex',
          'flex-direction': 'row',
          'align-items': 'center',
          'width': '390px',
          'height': '64px',
          'background-color': 'rgb(28, 29, 34)',
        },
        'children': [
          {
            'id': 'slot_loop',
            'tag': 'div',
            'slotExpr': '_tabSlot(context, i, index == i, onSelect)',
            'slotLoop': {'var': 'i', 'count': 'kAppTabCount'},
            'style': {
              'flex-grow': '1',
              'flex-shrink': '1',
              'flex-basis': '0px',
              'display': 'flex',
              'justify-content': 'center',
              'align-items': 'center',
            },
            'children': const [],
          },
          {
            'id': 'acc_slot',
            'tag': 'div',
            'slotExpr': '_tabAccessory(context)',
            'style': {
              'width': '56px',
              'height': '56px',
              'flex-shrink': '0',
            },
            'children': const [],
          },
        ],
      },
    }, id: 'tab_shell');

    final tmp = Directory.systemTemp.createTempSync('h2f_ir_slots_');
    try {
      emitPages(
        [page],
        tmp.path,
        const Options(plain: true, names: true, foldRepeats: true, splitStyles: true),
      );
      final dart = File('${tmp.path}/tab_shell.dart').readAsStringSync();
      expect(dart, contains('for (var i = 0; i < kAppTabCount; i++)'));
      expect(dart, contains('_tabSlot(context, i, index == i, onSelect)'));
      expect(dart, contains('_tabAccessory(context)'));
      // Ancestor must NEVER be const-wrapped or hoisted into a private widget without params.
      expect(dart, isNot(contains('class _TabBar')));
      expect(dart, isNot(contains('const Row(')));
      expect(dart, isNot(contains('const FlexLine(')));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
