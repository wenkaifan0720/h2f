import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

Map<String, dynamic> _el(
  String id,
  String tag,
  Map<String, String> style, [
  List<Object> children = const [],
  Map<String, String>? attrs,
]) => {
  'id': id,
  'tag': tag,
  'style': {'box-sizing': 'border-box', ...style},
  if (attrs != null) 'attrs': attrs,
  'children': children,
};

Map<String, dynamic> _txt(String text) => {'text': text};

// Hand-written v3 inputs may still use logical names directly in style.
Map<String, dynamic> _logicalControlsPage() => {
  'format': 'h2f.page/3',
  'root': _el('body', 'body', {
    'display': 'flex',
    'flex-direction': 'column',
    'align-items': 'flex-start',
    'padding-inline-start': '16px',
  }, [
    for (final kind in ['checkbox', 'radio', 'email', 'textarea', 'range'])
      {
        ..._el(kind, kind == 'textarea' ? kind : 'input', {
          'display': 'block',
          'margin-inline-start': '3px',
          'padding-inline-end': '2px',
        }, [], {'type': kind}),
        'control': {'kind': kind},
      },
  ]),
};

Map<String, dynamic> _hardLayoutsPage() => {
  'width': 1440,
  'height': 1800,
  'root': _el('e0', 'body', {'display': 'block', 'background-color': 'rgb(244, 246, 251)', 'margin-top': '0px'}, [
    // 1. 2D Asymmetric Bento Grid (grid-column: span 2; grid-row: span 2 + tall rail)
    _el('bento', 'section', {
      'display': 'grid',
      'grid-template-columns': 'repeat(4, minmax(0px, 1fr))',
      'grid-auto-rows': 'minmax(120px, auto)',
      'column-gap': '12px',
      'row-gap': '12px',
      'padding-top': '16px',
      'padding-right': '16px',
      'padding-bottom': '16px',
      'padding-left': '16px',
    }, [
      _el('bento_hero', 'div', {
        'display': 'flex',
        'flex-direction': 'column',
        'grid-column-start': 'span 2',
        'grid-column-end': 'auto',
        'grid-row-start': 'span 2',
        'grid-row-end': 'auto',
        'background-color': 'rgb(255, 255, 255)',
        'padding-top': '16px',
        'padding-bottom': '16px',
        'padding-left': '16px',
        'padding-right': '16px',
      }, [_txt('Bento Hero 2x2')]),
      _el('bento_a', 'div', {'display': 'block', 'background-color': 'rgb(255, 255, 255)', 'padding-top': '12px'}, [
        _txt('Tile A'),
      ]),
      _el('bento_tall', 'div', {
        'display': 'flex',
        'flex-direction': 'column',
        'grid-row-start': 'span 2',
        'grid-row-end': 'auto',
        'background-color': 'rgb(255, 255, 255)',
        'padding-top': '12px',
      }, [_txt('Tall Rail 1x2')]),
      _el('bento_b', 'div', {'display': 'block', 'background-color': 'rgb(255, 255, 255)', 'padding-top': '12px'}, [
        _txt('Tile B'),
      ]),
    ]),

    // 2. Multi-row globally-aligned `auto minmax(0, 1fr) auto auto` matrix + `1 / -1` divider
    _el('matrix', 'section', {
      'display': 'grid',
      'grid-template-columns': 'auto minmax(0px, 1fr) auto auto',
      'align-items': 'center',
      'background-color': 'rgb(255, 255, 255)',
    }, [
      _el('m1_c1', 'div', {'display': 'block', 'padding-left': '12px', 'padding-right': '12px', 'white-space': 'nowrap'}, [_txt('edge-ingress')]),
      _el('m1_c2', 'div', {'display': 'block', 'min-width': '0px', 'overflow': 'hidden', 'text-overflow': 'ellipsis', 'white-space': 'nowrap'}, [_txt('Anycast TLS termination and rate shaping')]),
      _el('m1_c3', 'div', {'display': 'block', 'padding-left': '12px', 'white-space': 'nowrap'}, [_txt('8.2 ms')]),
      _el('m1_c4', 'div', {'display': 'block', 'padding-left': '12px', 'padding-right': '12px', 'white-space': 'nowrap'}, [_txt('Healthy')]),
      _el('m_div', 'div', {
        'display': 'block',
        'grid-column-start': '1',
        'grid-column-end': '-1',
        'background-color': 'rgb(224, 236, 255)',
        'padding-top': '6px',
        'padding-bottom': '6px',
        'padding-left': '12px',
      }, [_txt('Regional Data Plane')]),
      _el('m2_c1', 'div', {'display': 'block', 'padding-left': '12px', 'padding-right': '12px', 'white-space': 'nowrap'}, [_txt('media-transcoder-v3')]),
      _el('m2_c2', 'div', {'display': 'block', 'min-width': '0px', 'overflow': 'hidden', 'text-overflow': 'ellipsis', 'white-space': 'nowrap'}, [_txt('AVIF and WebP resizing pipeline')]),
      _el('m2_c3', 'div', {'display': 'block', 'padding-left': '12px', 'white-space': 'nowrap'}, [_txt('128.4 ms')]),
      _el('m2_c4', 'div', {'display': 'block', 'padding-left': '12px', 'padding-right': '12px', 'white-space': 'nowrap'}, [_txt('Degraded')]),
    ]),

    // 3. Weighted flex-shrink competition row (shrink: 0 vs 1 vs 3)
    _el('shrink_row', 'div', {
      'display': 'flex',
      'flex-direction': 'row',
      'align-items': 'center',
      'column-gap': '10px',
      'padding-left': '12px',
      'padding-right': '12px',
      'overflow': 'hidden',
    }, [
      _el('sr_badge', 'span', {'display': 'block', 'flex-grow': '0', 'flex-shrink': '0', 'white-space': 'nowrap'}, [_txt('US-EAST-1')]),
      _el('sr_pri', 'span', {
        'display': 'block',
        'flex-grow': '1',
        'flex-shrink': '1',
        'flex-basis': '260px',
        'min-width': '0px',
        'white-space': 'nowrap',
        'overflow': 'hidden',
        'text-overflow': 'ellipsis',
      }, [_txt('prod-checkout-orchestrator-deployment-842')]),
      _el('sr_sec', 'span', {
        'display': 'block',
        'flex-grow': '1',
        'flex-shrink': '3',
        'flex-basis': '320px',
        'min-width': '0px',
        'white-space': 'nowrap',
        'overflow': 'hidden',
        'text-overflow': 'ellipsis',
      }, [_txt('sha256:9f41e8c2 committed across 48 replicas in 3 zones')]),
      _el('sr_btn', 'a', {'display': 'block', 'flex-grow': '0', 'flex-shrink': '0', 'white-space': 'nowrap'}, [_txt('Inspect')], {'href': '/logs/842'}),
    ]),

    // 4. flex-wrap: wrap + flex-grow: 1 adaptive strip (5 tiles, flex: 1 1 180px)
    _el('wrap_grow', 'div', {
      'display': 'flex',
      'flex-direction': 'row',
      'flex-wrap': 'wrap',
      'column-gap': '12px',
      'row-gap': '12px',
    }, [
      for (var i = 1; i <= 5; i++)
        _el('wg_$i', 'div', {
          'display': 'flex',
          'flex-direction': 'column',
          'flex-grow': '1',
          'flex-shrink': '1',
          'flex-basis': '180px',
          'background-color': 'rgb(255, 255, 255)',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'padding-left': '12px',
          'padding-right': '12px',
        }, [_txt('Metric $i')]),
    ]),

    // 5. Mixed InlineFlow + float: left + multi-line highlighted inline span
    _el('editorial', 'div', {'display': 'flow-root', 'padding-top': '16px', 'padding-bottom': '16px', 'padding-left': '16px', 'padding-right': '16px'}, [
      _el('float_q', 'aside', {
        'display': 'block',
        'float': 'left',
        'width': '160px',
        'margin-right': '16px',
        'margin-bottom': '8px',
        'background-color': 'rgb(237, 241, 248)',
        'padding-top': '10px',
        'padding-bottom': '10px',
        'padding-left': '10px',
        'padding-right': '10px',
      }, [_txt('95.7% Native')]),
      _el('ed_p', 'p', {'display': 'block', 'line-height': '24px'}, [
        _txt('Press '),
        _el('kbd', 'span', {'display': 'inline-block', 'padding-left': '6px', 'padding-right': '6px', 'background-color': 'rgb(237, 241, 248)'}, [_txt('Cmd+K')]),
        _txt(' to open '),
        _el('pill', 'span', {'display': 'inline-flex', 'align-items': 'center', 'vertical-align': 'middle', 'padding-left': '8px', 'padding-right': '8px', 'background-color': 'rgb(224, 236, 255)'}, [_txt('Traffic Shift')]),
        _txt(' and confirm '),
        _el('hl', 'span', {'display': 'inline', 'background-color': 'rgb(254, 240, 138)', 'padding-top': '1px', 'padding-bottom': '1px', 'padding-left': '4px', 'padding-right': '4px', 'border-top-left-radius': '4px', 'border-top-right-radius': '4px', 'border-bottom-left-radius': '4px', 'border-bottom-right-radius': '4px'}, [
          _txt('multi-line highlighted inline announcements wrap cleanly across viewport widths'),
        ]),
        _txt(' without overlapping the floated box.'),
      ]),
    ]),

    // 6. Sticky sidebar + horizontal grid-auto-flow: column scroll + auto-fit cards
    _el('split_rail', 'section', {
      'display': 'grid',
      'grid-template-columns': '200px minmax(0px, 1fr)',
      'column-gap': '16px',
      'align-items': 'start',
    }, [
      _el('sticky_aside', 'aside', {
        'display': 'flex',
        'flex-direction': 'column',
        'position': 'sticky',
        'top': '16px',
        'row-gap': '8px',
        'background-color': 'rgb(255, 255, 255)',
        'padding-top': '12px',
        'padding-bottom': '12px',
        'padding-left': '12px',
        'padding-right': '12px',
      }, [
        _el('nav_a', 'a', {'display': 'block'}, [_txt('Bento')], {'href': '#bento'}),
        _el('nav_b', 'a', {'display': 'block'}, [_txt('Matrix')], {'href': '#matrix'}),
      ]),
      _el('rail_main', 'div', {'display': 'flex', 'flex-direction': 'column', 'row-gap': '16px', 'min-width': '0px'}, [
        _el('h_scroll', 'div', {'display': 'block', 'overflow-x': 'auto'}, [
          _el('h_track', 'div', {
            'display': 'grid',
            'grid-auto-flow': 'column',
            'grid-auto-columns': 'minmax(200px, 40%)',
            'column-gap': '12px',
          }, [
            for (var i = 1; i <= 4; i++)
              _el('sc_$i', 'div', {'display': 'block', 'height': '80px', 'background-color': 'rgb(255, 255, 255)'}, [
                _txt('Slide $i'),
              ]),
          ]),
        ]),
        _el('autofit', 'div', {
          'display': 'grid',
          'grid-template-columns': 'repeat(auto-fit, minmax(180px, 1fr))',
          'column-gap': '12px',
          'row-gap': '12px',
        }, [
          _el('af_1', 'div', {'display': 'flex', 'flex-direction': 'column', 'background-color': 'rgb(255, 255, 255)', 'padding-top': '12px', 'padding-bottom': '12px'}, [
            _el('af_1_t', 'div', {'display': 'block'}, [_txt('Short')]),
            _el('af_1_f', 'div', {'display': 'block', 'margin-top': 'auto'}, [_txt('Footer 1')]),
          ]),
          _el('af_2', 'div', {'display': 'flex', 'flex-direction': 'column', 'background-color': 'rgb(255, 255, 255)', 'padding-top': '12px', 'padding-bottom': '12px'}, [
            _el('af_2_t', 'div', {'display': 'block'}, [_txt('Much longer multi-line card description that stretches the shared auto-fit grid row track taller than sibling cards')]),
            _el('af_2_f', 'div', {'display': 'block', 'margin-top': 'auto'}, [_txt('Footer 2')]),
          ]),
        ]),
      ]),
    ]),
  ]),
};

Map<String, dynamic> _wave41NativePage() => {
  'width': 390,
  'height': 844,
  'root': _el('r0', 'body', {'display': 'block', 'width': '390px', 'background-color': 'rgb(255, 255, 255)'}, [
    // A. Single-child aspect-ratio photo wrapper with max-width: 100% -> native AspectRatio, zero FlexLine/Compressible
    _el('ar_wrap', 'div', {'display': 'block', 'aspect-ratio': '16 / 9', 'overflow': 'hidden'}, [
      {
        'id': 'ar_svg',
        'tag': 'svg',
        'style': {'display': 'block', 'width': '100%', 'height': '100%', 'max-width': '100%', 'box-sizing': 'border-box'},
        'svg': '<svg viewBox="0 0 160 90" xmlns="http://www.w3.org/2000/svg"><rect width="160" height="90" fill="#2563eb"/></svg>',
        'children': const [],
      },
    ]),
    // B. Mixed align-self horizontal Row (align-items: center + child align-self: stretch) -> native Row
    _el('mixed_row', 'div', {
      'display': 'flex',
      'flex-direction': 'row',
      'height': '52px',
      'align-items': 'center',
      'column-gap': '12px',
    }, [
      _el('mr_icon', 'div', {'display': 'block', 'width': '30px', 'height': '30px', 'background-color': 'rgb(37, 99, 235)'}),
      _el('mr_body', 'div', {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%', 'align-self': 'stretch'}, [
        _txt('Stretched list row body'),
      ]),
    ]),
    // C. Bounded-width non-stretched Column with align-self: stretch + align-self: flex-end -> native Column
    _el('mixed_col', 'div', {
      'display': 'flex',
      'flex-direction': 'column',
      'align-items': 'center',
      'row-gap': '8px',
    }, [
      _el('mc_a', 'div', {'display': 'block', 'width': '120px', 'height': '20px'}, [_txt('Centered')]),
      _el('mc_b', 'div', {'display': 'block', 'align-self': 'flex-end', 'width': '80px', 'height': '20px'}, [_txt('Right')]),
      _el('mc_c', 'div', {'display': 'block', 'align-self': 'stretch', 'height': '24px'}, [_txt('Stretched')]),
    ]),
    // D. 5-item segmented control [flex:1, 1px, flex:1, 1px, flex:1] -> native Row
    _el('seg_row', 'div', {'display': 'flex', 'flex-direction': 'row', 'height': '36px', 'align-items': 'center'}, [
      _el('seg_1', 'div', {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%'}, [_txt('Day')]),
      _el('seg_d1', 'div', {'display': 'block', 'width': '1px', 'height': '16px', 'flex-shrink': '0', 'background-color': 'rgb(200, 200, 200)'}),
      _el('seg_2', 'div', {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%'}, [_txt('Week')]),
      _el('seg_d2', 'div', {'display': 'block', 'width': '1px', 'height': '16px', 'flex-shrink': '0', 'background-color': 'rgb(200, 200, 200)'}),
      _el('seg_3', 'div', {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%'}, [_txt('Month')]),
    ]),
    // E. Multi-child fixed-height block flow -> native OverflowBox + Column
    _el('fixed_blk', 'div', {'display': 'block', 'height': '40px'}, [
      _el('fb_1', 'div', {'display': 'block', 'height': '28px'}, [_txt('Line 1')]),
      _el('fb_2', 'div', {'display': 'block', 'height': '28px'}, [_txt('Line 2 overflows')]),
    ]),
    // F. Single-child fixed-height block whose child exceeds parent height -> native OverflowBox
    _el('prog_bar', 'div', {'display': 'block', 'width': '100%', 'height': '6px', 'background-color': 'rgb(220, 224, 232)'}, [
      _el('prog_tick', 'div', {'display': 'block', 'width': '2px', 'height': '14px', 'background-color': 'rgb(15, 23, 42)'}),
    ]),
    // G. height: 100% flex column inside indefinite auto-height block -> native Column
    _el('indef_blk', 'div', {'display': 'block'}, [
      _el('indef_col', 'div', {'display': 'flex', 'flex-direction': 'column', 'height': '100%', 'row-gap': '6px'}, [
        _el('ic_1', 'div', {'display': 'block', 'flex-grow': '1', 'min-height': '0px'}, [_txt('Card Title')]),
        _el('ic_2', 'div', {'display': 'block'}, [_txt('Card Sub')]),
      ]),
    ]),
  ]),
};

void main() {
  test('Wave 41 native lowerings eliminate FlexLine/Compressible on 7 common CSS patterns', () {
    final page = Page.fromJson(_wave41NativePage(), id: 'wave41-native');
    final em = Emitter(page, Tokens(), options: const Options(plain: true, states: true))..lower();
    final code = em.render();
    expect(code, isNot(contains('FlexLine(')), reason: 'All 7 Wave 41 patterns should lower without FlexLine');
    expect(code, isNot(contains('FlexCell(')), reason: 'All 7 Wave 41 patterns should lower without FlexCell');
    expect(code, isNot(contains('Compressible(')), reason: 'max-width:100% SVG inside aspect-ratio should not wrap Compressible');
    expect(code, contains('AspectRatio('));
    expect(code, contains('OverflowBox('));
    expect(code, contains('Row('));
    expect(code, contains('Column('));
  });

  test('Hard web layouts (2D bento, auto-1fr matrix, weighted flex-shrink, wrap+grow, inline+float, sticky+scroll+auto-fit) analyze and mount cleanly at 320/390/1440px', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_hard_layouts_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final pages = [
      Page.fromJson(_hardLayoutsPage(), id: 'hard-layouts'),
      Page.fromJson(_wave41NativePage(), id: 'wave41-native'),
      Page.fromJson(_logicalControlsPage(), id: 'logical-controls'),
    ];
    writePackage(
      pages,
      tmp.path,
      name: 'h2f_hard_layouts_test',
      options: const Options(plain: true, states: true, splitStyles: true, splitSections: true, webLinks: false),
    );

    // Add live layout verification widget test across 320px, 390px, and 1440px.
    File('${tmp.path}/test/hard_layouts_mount_test.dart').writeAsStringSync(r'''
import 'package:css_box/css_box.dart';
import 'package:css_box/legacy.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_hard_layouts_test/h2f_hard_layouts_test.dart';
import 'package:h2f_hard_layouts_test/src/form_controls.dart';

void main() {
  for (final width in [320.0, 390.0, 1440.0]) {
    testWidgets('HardLayouts mounts with zero overflow at ${width.toInt()}px', (tester) async {
      tester.view.physicalSize = Size(width, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? lastRoute;
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFFFFFFFF),
          builder: (context, _) => HardLayouts(onNavigate: (r) => lastRoute = r),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Bento Hero 2x2'), findsOneWidget);
      expect(find.text('edge-ingress'), findsOneWidget);
      expect(find.text('media-transcoder-v3'), findsOneWidget);
      expect(find.text('Metric 5'), findsOneWidget);
      expect(find.text('Footer 1'), findsOneWidget);
      expect(find.text('Footer 2'), findsOneWidget);

      if (width == 1440.0) {
        // Matrix column 2 must start at the same x across rows (global auto track alignment).
        final c1r1 = tester.getTopLeft(find.text('Anycast TLS termination and rate shaping')).dx;
        final c1r2 = tester.getTopLeft(find.text('AVIF and WebP resizing pipeline')).dx;
        expect((c1r1 - c1r2).abs(), lessThan(1.0));
        // Auto-fit equal-height cards must align pinned footers at the same bottom y.
        final f1y = tester.getBottomLeft(find.text('Footer 1')).dy;
        final f2y = tester.getBottomLeft(find.text('Footer 2')).dy;
        expect((f1y - f2y).abs(), lessThan(1.0));
        // Float: left pull-quote must flow BESIDE the rich inline paragraph, not stacked above it.
        expect(find.byType(FloatFlow), findsWidgets);
        expect(find.byType(MiddleBaseline), findsOneWidget);
        final floatBox = tester.getRect(
          find.byWidgetPredicate((w) => w is FloatSlot && w.float == FloatSide.left),
        );
        final pillBox = tester.getRect(find.text('Traffic Shift'));
        expect(pillBox.left, greaterThan(floatBox.right), reason: 'Inline pill should wrap beside float: left box');
        expect(pillBox.top, lessThan(floatBox.bottom + 24), reason: 'Paragraph should sit beside float: left box, not below it');
        final hasInlineFrame = tester.widgetList<FloatText>(find.byType(FloatText)).any(
          (ft) => (ft.text as TextSpan).children?.any((s) => s is InlineFrameSpan) ?? false,
        );
        expect(hasInlineFrame, isTrue, reason: 'Decorated inline span should lower to InlineFrameSpan inside FloatText');
      }

      // Clicking a link fires clean RouteScope.go callback.
      await tester.tap(find.text('Inspect'));
      await tester.pump();
      expect(lastRoute, '/logs/842');
    });
  }

  for (final width in [360.0, 390.0, 402.0, 440.0]) {
    testWidgets('Control sizes survive logical edges at ${width.toInt()}px', (tester) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(WidgetsApp(
        color: const Color(0xFFFFFFFF),
        builder: (context, _) => const LogicalControls(),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(HtmlCheckbox)), const Size.square(13));
      expect(tester.getSize(find.byType(HtmlRadio)), const Size.square(13));
      expect(tester.getSize(find.byType(HtmlRangeInput)), const Size(129, 16));
      expect(find.byType(HtmlTextInput), findsNWidgets(2));
      for (final field in find.byType(HtmlTextInput).evaluate()) {
        expect(field.size!.width, inInclusiveRange(120, 180));
      }
    });
  }

  testWidgets('Wave41Native mounts with zero overflow at 390px', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        builder: (context, _) => const Wave41Native(),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Stretched list row body'), findsOneWidget);
    expect(find.text('Line 2 overflows'), findsOneWidget);
  });
}
''');

    var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: tmp.path);
    if (pub.exitCode != 0) {
      pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: tmp.path);
    }
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');

    final analyze = await Process.run(
      _flutter,
      ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: tmp.path,
    );
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');

    final testRun = await Process.run(
      _flutter,
      ['test', '--no-pub', 'test/hard_layouts_mount_test.dart'],
      workingDirectory: tmp.path,
    );
    expect(testRun.exitCode, 0, reason: '${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
