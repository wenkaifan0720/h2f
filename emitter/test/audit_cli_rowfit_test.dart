import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

import '../bin/h2f.dart' as h2f_cli;

Page _liveRowPage({required int fixedWidth, required int containerWidth}) {
  Map<String, Object?> fixedPicture(String id) => {
    'id': id,
    'tag': 'svg',
    'attrs': {'width': '$fixedWidth', 'height': '24', 'viewBox': '0 0 $fixedWidth 24'},
    'svg': '<svg xmlns="http://www.w3.org/2000/svg" width="$fixedWidth" height="24" viewBox="0 0 $fixedWidth 24"><rect width="$fixedWidth" height="24" fill="#1e293b"/></svg>',
    'style': {
      'display': 'block',
      'width': '${fixedWidth}px',
      'height': '24px',
      'flex-shrink': '0',
    },
  };
  return Page.fromJson(
    {
      'format': 'h2f.page/3',
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'e0',
        'tag': 'html',
        'style': {'display': 'block', 'width': '390px'},
        'children': [
          {
            'id': 'e1',
            'tag': 'body',
            'style': {'display': 'block', 'margin': '0px', 'width': '390px'},
            'children': [
              {
                'id': 'e2',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'flex-wrap': 'nowrap',
                  'width': '${containerWidth}px',
                  'column-gap': '8px',
                },
                'children': [
                  fixedPicture('e3'),
                  fixedPicture('e4'),
                  {
                    'id': 'e5',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'component': {
                      'bind': {'text': 'title'},
                    },
                    'children': [
                      {'text': 'Live label'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    },
    id: 'live_row',
  );
}

void main() {
  group('Track H3: live-row rigid overflow guard in _sharesByWeight', () {
    test('falls back to FlexLine when fixed rigid siblings exceed row room beside a live item', () {
      final page = _liveRowPage(fixedWidth: 180, containerWidth: 300);
      final tmp = Directory.systemTemp.createTempSync('h2f_live_row_overflow_');
      try {
        final emitted = emitPages(
          [page],
          tmp.path,
          const Options(layoutPolicy: LayoutPolicy.responsive),
        );
        final code = emitted.sources.values.join('\n');
        expect(code, contains('FlexLine('));
        expect(code, isNot(matches(RegExp(r'\bRow\('))));
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    test('keeps Row with Flexible when fixed rigid siblings fit inside row room beside a live item', () {
      final page = _liveRowPage(fixedWidth: 60, containerWidth: 300);
      final tmp = Directory.systemTemp.createTempSync('h2f_live_row_fit_');
      try {
        final emitted = emitPages(
          [page],
          tmp.path,
          const Options(layoutPolicy: LayoutPolicy.responsive),
        );
        final code = emitted.sources.values.join('\n');
        expect(code, matches(RegExp(r'\bRow\(')));
        expect(code, contains('Flexible('));
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });
  });

  group('Track H3: h2f --verify path resolution and option forwarding', () {
    test('resolves relative paths against caller CWD and forwards viewport/widths/tailwind', () {
      final caller = Directory.systemTemp.createTempSync('h2f_verify_args_');
      try {
        final args = h2f_cli.buildVerifyCheckArgs(
          emitterRootPath: '/opt/h2f/emitter',
          input: 'pages/home.html',
          out: 'out/pkg',
          tolerance: '0.5',
          viewport: '412x915',
          widths: '390,768,1280',
          tailwind: false,
          siteRoot: 'pages',
          fontsDir: 'fonts',
          harness: 'tmp/harness',
          callerCwd: caller.path,
        );
        expect(args[0], 'run');
        expect(args[1], '/opt/h2f/emitter/bin/check_convert.dart');
        expect(args[2], '${caller.path}/pages/home.html');
        expect(args[args.indexOf('-o') + 1], '${caller.path}/out/pkg');
        expect(args[args.indexOf('--viewport') + 1], '412x915');
        expect(args[args.indexOf('--widths') + 1], '390,768,1280');
        expect(args, contains('--no-tailwind'));
        expect(args[args.indexOf('--site-root') + 1], '${caller.path}/pages');
        expect(args[args.indexOf('--fonts-dir') + 1], '${caller.path}/fonts');
        expect(args[args.indexOf('--harness') + 1], '${caller.path}/tmp/harness');
      } finally {
        caller.deleteSync(recursive: true);
      }
    });
  });
}
