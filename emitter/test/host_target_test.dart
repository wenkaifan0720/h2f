/// Host slots keep their enclosing screen's typed state graph.
@Timeout(Duration(minutes: 12))
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart' show MapX;
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart' show IrDef;
import 'package:test/test.dart';

import 'wave26c_support.dart';

final _example = htmlPage(
  '<input id="a" type="checkbox"><input id="b" type="checkbox">'
  '<header>Head</header><main>Body</main><button>Send</button>'
  '<footer><label for="a">Select</label><label for="b">Agree</label></footer>'
  '<aside><div>Hi</div><span>Fixed</span></aside>',
  css: '''
input{display:none}
header{background:#fed}
#a:checked ~ main{color:purple}
#a:checked ~ #b:checked ~ button{color:green}
aside{display:flex;gap:8px;align-items:flex-start}
aside span{width:80px;flex:none}
@media(orientation:landscape){header{background:blue}footer{display:none}}
@media(min-height:600px){main{background:red}}
@media(prefers-color-scheme:dark){header{background:black}}
''',
);

Page _withBindings(Page page) {
  final root = page.root.toJson();
  for (final node in ((root['children'] as List).first['children'] as List)) {
    if (node['tag'] == 'button') {
      node['callback'] = 'onSend';
      node['interactive'] = true;
    }
    if (node['tag'] == 'aside') {
      node['children'][0]['hostSlot'] = {
        'role': 'host.live',
        'params': {
          'label': {'ref': 'label'},
        },
        'actionId': 'onFoo',
      };
    }
  }
  return Page.fromJson({
    'root': root,
    'stateIndex': page.stateIndex,
    'tokens': page.tokens,
    'darkTokens': page.darkTokens,
    'openers': page.openers,
    'closers': page.closers,
  }, id: page.id);
}

HostTarget _host({String Function(HostRegion)? sectionName, bool pinned = false}) => HostTarget(
  regions: HostRegions(
    shell: 'host.Shell',
    regionOf: (node) => switch (node.tag) {
      'header' || 'input' => HostRegion.head,
      'footer' => HostRegion.dock,
      'aside' => HostRegion.layer,
      _ => HostRegion.body,
    },
    sectionName: sectionName,
    minimumWidth: 288,
    maxHeights: {
      if (pinned)
        for (final slot in [HostRegion.head, HostRegion.dock])
          slot: Call('host.pinnedHeight', pos: [const Param('context')], ctorConst: false),
    },
  ),
  parameters: const {'label': 'String'},
  isDark: 'host.dark(context)',
  imports: const {'host': 'package:app/host.dart'},
  layoutPolicy: LayoutPolicy.responsive,
  splitSections: true,
);

void main() {
  test('standalone is the default and option copies retain the host', () {
    final host = _host();
    expect(const Options().hostTarget, same(HostTarget.standalone));
    expect(Options(hostTarget: host).forPackage('app').withKeyedFamilies({'Face'}).hostTarget, same(host));
    withPages({'sample': htmlPage('<p>First</p>')}, (pages) {
      final a = inTempDir((dir) => emitPages(pages, dir.path, const Options()));
      final b = inTempDir((dir) => emitPages(pages, dir.path, const Options(hostTarget: HostTarget.standalone)));
      expect(a.sources, b.sources);
    });
  });

  test('projection keeps whole predicates and cross-slot owners', () {
    withPages({'sample': _example}, (pages) {
      final page = _withBindings(pages.single);
      final target = _host();
      final plan = target.regions!.project(page);
      expect(plan.reads[HostRegion.head], contains('media:o=landscape'));
      expect(plan.reads[HostRegion.dock], contains('media:o=landscape'));
      expect(plan.reads[HostRegion.body], containsAll(['media:h>=600', 'e2:checked e3:checked']));
      expect(plan.ownersOf(HostRegion.body), containsAll(['e2', 'e3']));
      expect(plan.regionById['e2'], HostRegion.head);
      expect(plan.regionById['e3'], HostRegion.head);
      final emitted = inTempDir((dir) => emitPages([page], dir.path, Options(hostTarget: target, verifyIr: true)));
      final parts = emitted.sources;
      expect(parts['sample/head.dart'], contains('size.width > size.height'));
      expect(parts['sample/dock.dart'], contains('size.width > size.height'));
      final body = parts['sample/body.dart']!;
      expect(body, contains('context.h >= 600'));
      expect(body, contains('controller.aChecked.value && controller.bChecked.value'));
      expect(body, contains('Listenable.merge'));
      expect(body, contains('widget.onSend'));
      expect(parts['sample/layer.dart'], contains('widget.onFoo'));
      expect(parts['sample/layer.dart'], contains('label: widget.label'));
      expect(parts['sample/layer.dart'], contains('Flexible('));
      expect(parts['sample/layer.dart'], contains('SizedBox(width: 80'));
      expect(parts['sample/layer.dart'], isNot(contains('Intrinsic')));
      final code = parts.values.join('\n');
      expect(code, contains('host.dark(context)'));
      expect(code, isNot(contains('context.isDark')));
      expect(code, isNot(contains('Transform.translate')));
      expect(code, isNot(contains('OverflowBox')));
    });
  });

  test('two libraries allocate their own lowerCamelCase names and print sections once', () {
    withPages({'first': _example, 'second': _example}, (pages) {
      var calls = 0;
      final host = _host(
        sectionName: (region) {
          calls++;
          return '_BodyW600';
        },
      );
      final emitted = inTempDir(
        (dir) => emitPages(
          pages.map(_withBindings).toList(),
          dir.path,
          Options(hostTarget: host, verifyIr: true, splitStyles: true),
        ),
      );
      expect(emitted.diagnostics, isEmpty);
      expect(calls, 8);
      for (final id in ['first', 'second']) {
        final code = emitted.sources.entries.where((e) => e.key.startsWith('$id/')).map((e) => e.value).join('\n');
        final names = RegExp(r'Widget (_\w+)\(BuildContext context,').allMatches(code).map((m) => m[1]).toSet();
        expect(names, hasLength(4));
        expect(names, contains('_bodyW600'));
        expect(code, isNot(contains('_BodyW600')));
        expect(code, contains('widget.onSend'));
      }
    });
  });

  test('typed image, provider, SVG and font hooks have separate arguments', () {
    Call hook(String name, Call original) => Call('host.$name', pos: [original], ctorConst: false);
    final target = HostTarget(
      picture: (original) => hook('image', original),
      pictureProvider: (original) => hook('provider', original),
      svg: (original) => hook('svg', original),
      font: (original) => hook('font', original),
      imports: const {'host': 'package:app/host.dart'},
    );
    final provider = Call('pictures', pos: [Lit.string('map.png')]);
    expect(target.bindAsset(provider).render(), contains('host.provider('));
    final image = Call('Image', named: {'image': provider, 'width': const Lit('20')});
    expect((target.bindAsset(image) as Call).pos.single, same(image));
    final ordinary = Call('TextStyle');
    expect(target.bindAsset(ordinary), same(ordinary));
    withPages({'sample': htmlPage('<p>Words</p><svg width="16" height="16"><path d="M0 0L4 4Z"/></svg>')}, (pages) {
      final code = inTempDir((dir) => emitPages(pages, dir.path, Options(hostTarget: target, verifyIr: true)))
          .sources
          .values
          .join('\n');
      expect(code, contains("import 'package:app/host.dart' as host;"));
      expect(code, contains('host.font('));
      expect(code, contains('host.svg('));
    });
  });

  test('extracted ambient checkbox writers forward a mutation through intermediate components', () {
    final page = Page.fromJson({
      'root': {
        'id': 'root',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'a',
            'tag': 'input',
            'attrs': {'type': 'checkbox', 'id': 'a'},
            'style': {'display': 'none'},
            'children': [],
          },
        ],
      },
    }, id: 'ambient');
    final graph = PostStateGraphForTest(
      page,
      Call('StateOwner', named: {'id': Lit.string('a'), 'child': Call('_Panel')}),
      defs: [
        IrDef('_Panel', Call('_Field')),
        IrDef(
          '_Field',
          Call(
            'StateToggle',
            named: {
              'toggle': Lit.string(':checked'),
              'action': Lit.string('toggle'),
              'child': Call(
                'SizedBox',
                named: {
                  'width': Call(
                    'context.state',
                    pos: [
                      const Lit('10'),
                      MapX([':checked'], [const Lit('20')]),
                    ],
                    ctorConst: false,
                  ),
                },
              ),
            },
            ctorConst: false,
          ),
        ),
      ],
    );
    graph
      ..lowerHomes()
      ..emitter.finishLowering();
    expect(graph.emitter.unresolvedStateKeys, isEmpty);
    expect(graph.emitter.verifyIr(), isEmpty);
    final code = graph.emitter.render();
    expect(code, contains('onToggleChecked'));
    expect(code, contains('onToggleChecked();'));
    expect(code, isNot(contains('StateToggle(')));
  });

  test('declared callback types bind once and conflicting host names fail before printing', () {
    withPages({'sample': _example}, (pages) {
      final page = _withBindings(pages.single);
      final base = _host();
      final host = HostTarget(
        regions: base.regions,
        imports: base.imports,
        splitSections: true,
        parameters: const {'label': 'String', 'onSend': 'VoidCallback', 'onFoo': 'VoidCallback?'},
      );
      final code = inTempDir((dir) => emitPages([page], dir.path, Options(hostTarget: host, verifyIr: true)))
          .sources
          .values
          .join('\n');
      expect(code, contains('required this.onSend'));
      expect(code, contains('required this.onFoo'));
      expect(code, contains('onTap: widget.onSend'));
      expect(code, contains('onTap: widget.onFoo'));
      expect(code, isNot(contains('onSend2')));
      expect(code, isNot(contains('onFoo2')));
      for (final invalid in const [
        HostTarget(parameters: {'widget': 'String'}),
        HostTarget(parameters: {'host': 'String'}, imports: {'host': 'package:app/host.dart'}),
        HostTarget(imports: {'wrong name': 'package:app/host.dart'}),
      ]) {
        expect(() => Emitter(page, Tokens(), options: Options(hostTarget: invalid)), throwsFormatException);
      }
    });
  });

  test('writePackage forwards host preview arguments to the catalog and route constructors', () {
    withPages({'first': htmlPage('<a href="second.html">Next</a>'), 'second': htmlPage('Done')}, (pages) {
      inTempDir((dir) {
        final target = HostTarget(
          parameters: const {'label': 'String'},
          previewArguments: {'label': Lit.string('Example')},
        );
        writePackage(
          pages,
          dir.path,
          name: 'host_preview',
          options: Options(hostTarget: target, verifyIr: true),
        );
        final catalog = File('${dir.path}/lib/host_preview.dart').readAsStringSync();
        expect(catalog, contains("First(label: 'Example')"));
        expect(catalog, contains("Second(label: 'Example')"));
        final router = File('${dir.path}/example/lib/main.dart').readAsStringSync();
        expect(router, contains("label: 'Example'"));
        expect(router, isNot(contains('const First()')));
      });
    });
  });

  test('a compound condition can undo the effect of an initially checked sibling', () {
    withPages({'sample': _example.replaceFirst('id="a"', 'id="a" checked')}, (pages) {
      final emitted = inTempDir(
        (dir) => emitPages([_withBindings(pages.single)], dir.path, Options(hostTarget: _host(), verifyIr: true)),
      );
      expect(emitted.emitters.single.unresolvedStateKeys, isEmpty);
      final body = emitted.sources['sample/body.dart']!;
      expect(body, contains('controller.aChecked.value'));
      expect(body, contains('controller.bChecked.value'));
      expect(body, contains('Listenable.merge'), reason: body);
    });
  });

  test('an IR text binding stays flexible when its sample and former parent fit', () {
    final html = htmlPage(
      """<section><main><span data-h2f-bind='{"text":"title"}'>Hi</span><b>42</b></main></section>""",
      css: 'section{width:1200px;display:flex}main{display:flex;gap:8px;flex:none}b{width:60px;flex:none}',
    );
    withPages({'sample': html}, (pages) {
      final host = HostTarget(
        layoutPolicy: LayoutPolicy.responsive,
        regions: HostRegions(
          shell: 'host.Shell',
          regionOf: (_) => HostRegion.body,
          container: (p) => p.elements.firstWhere((n) => n.tag == 'section'),
          minimumWidth: 288,
        ),
        imports: const {'host': 'package:app/host.dart'},
      );
      final code = inTempDir((dir) => emitPages(pages, dir.path, Options(hostTarget: host, verifyIr: true)))
          .sources
          .values
          .join('\n');
      expect(code, contains('Flexible('));
      expect(code, contains('SizedBox(width: 60'));
      expect(code, isNot(contains('OverflowBox')));
    });
  });

  test('a responsive target skips glyph compensation while exact layout retains it', () {
    withPages({'tracking': htmlPage('<p>Tracked</p>', css: 'p{font-size:30px;letter-spacing:2px}')}, (pages) {
      const app = HostTarget(layoutPolicy: LayoutPolicy.responsive);
      String code(LayoutPolicy? policy) =>
          inTempDir((dir) => emitPages(pages, dir.path, Options(hostTarget: app, layoutPolicy: policy, verifyIr: true)))
              .sources
              .values
              .join('\n');
      expect(code(null), isNot(contains('Transform.translate(')));
      expect(code(LayoutPolicy.chromeExact), contains('Transform.translate('));
    });
  });

  test('a real host rotates, updates both labels and lays out live text at 1.5x', () {
    withPages(
      {
        'sample': _example,
        'seeded': _example.replaceFirst('id="a"', 'id="a" checked'),
        'pinned': htmlPage(
          '<header><p>Top</p><div style="height:800px"></div><p>End</p></header>'
          '<main>Room</main><footer>Short</footer>',
        ),
      },
      (pages) => inTempDir((dir) {
        void write(String name, String text) => File('${dir.path}/$name')
          ..createSync(recursive: true)
          ..writeAsStringSync(text);
        write('pubspec.yaml', '''
name: app
environment:
  sdk: ^3.12.0
dependencies:
  flutter:
    sdk: flutter
  css_box: $cssBoxVersion
dev_dependencies:
  flutter_test:
    sdk: flutter
''');
        write('lib/host.dart', _shell);
        final emitted = emitPages(
          pages.map(_withBindings).toList(),
          '${dir.path}/lib/src',
          Options(hostTarget: _host(pinned: true), verifyIr: true, splitStyles: true),
        );
        expect(emitted.diagnostics, isEmpty);
        write('test/shell_test.dart', _exercise);
        for (final args in [
          ['pub', 'get', '--offline'],
          ['analyze', '--no-pub'],
          ['test', '--no-pub', '-r', 'expanded'],
        ]) {
          final run = Process.runSync(flutterBin, args, workingDirectory: dir.path);
          expect(run.exitCode, 0, reason: '$args\n${run.stdout}\n${run.stderr}');
        }
      }),
    );
  });
}

const _shell = r'''
import 'package:flutter/widgets.dart';

double pinnedHeight(BuildContext context) {
  final media = MediaQuery.of(context);
  return (media.size.height - media.padding.vertical - media.viewInsets.vertical).clamp(0, double.infinity) / 3;
}

bool dark(BuildContext context) => Directionality.of(context) == TextDirection.rtl;

Widget live(BuildContext context, {required String label, VoidCallback? onTap}) =>
  LayoutBuilder(builder: (context, constraints) {
    assert(constraints.hasBoundedWidth);
    return GestureDetector(onTap:onTap,child:Text(label));
  });

class Shell extends StatelessWidget {
  const Shell({super.key,required this.head,required this.body,required this.dock,required this.layer});
  final Widget head,body,dock,layer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: MediaQuery.paddingOf(context) + MediaQuery.viewInsetsOf(context),
    child: Column(crossAxisAlignment:CrossAxisAlignment.stretch, children:[
      head, Expanded(child: SingleChildScrollView(child:body)), dock, layer,
    ]),
  );
}
''';

const _exercise = r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/src/sample/sample.dart';
import 'package:app/src/seeded/seeded.dart';
import 'package:app/src/pinned/pinned.dart';

void main() {
  testWidgets('oversized pinned slots scroll and small slots keep their intrinsic height', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320,720));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MediaQuery(
      data:MediaQueryData(size:Size(320,720),viewInsets:EdgeInsets.only(bottom:240),
        padding:EdgeInsets.symmetric(horizontal:16),textScaler:TextScaler.linear(1.5)),
      child:Directionality(textDirection:TextDirection.ltr,child:Pinned(label:'Hi'))));
    Finder viewport(String text) => find.ancestor(of:find.text(text),matching:find.byType(SingleChildScrollView));
    expect(tester.getSize(viewport('Top')).height,160);
    expect(tester.getSize(viewport('Short')).height,tester.getSize(find.text('Short')).height);
    expect(tester.getSize(viewport('Room')).height,greaterThan(160));
    expect(find.text('End').hitTestable(),findsNothing);
    await tester.ensureVisible(find.text('End'));
    await tester.pumpAndSettle();
    expect(find.text('End').hitTestable(),findsOneWidget);
    expect(tester.takeException(),isNull);
  });


  testWidgets('an initially checked input turns a sibling condition off', (tester) async {
    await tester.pumpWidget(const MediaQuery(data:MediaQueryData(size:Size(390,844)),
      child:Directionality(textDirection:TextDirection.ltr,child:Seeded(label:'Hi'))));
    Color? button() => tester.widget<Text>(find.text('Send')).style?.color;
    expect(button(),isNot(const Color(0xff008000)));
    await tester.tap(find.text('Agree'));
    await tester.pumpAndSettle();
    expect(button(),const Color(0xff008000));
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(button(),isNot(const Color(0xff008000)));
  });

  testWidgets('one screen owns state across keyboard, scale and rotation', (tester) async {
    var sent = 0, picked = 0;
    const long = 'A live label that changes at runtime';
    Future<void> show(Size size, {double keyboard = 0, bool dark = false, String label = long}) async {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(size:size, padding:const EdgeInsets.symmetric(horizontal:16),
          textScaler:const TextScaler.linear(1.5), viewInsets:EdgeInsets.only(bottom:keyboard)),
        child:Directionality(textDirection:dark ? TextDirection.rtl : TextDirection.ltr,
          child: Sample(label:label,onSend:()=>sent++,onFoo:()=>picked++)),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(),isNull);
      expect(tester.getSize(find.text('Fixed')).width,80);
      expect(tester.getSize(find.text(label)).width,lessThanOrEqualTo(size.width - 32 - 8 - 80));
    }
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    const phone = Size(320,720);
    Color? colorOf(String s) => tester.widget<Text>(find.text(s)).style?.color;
    Color header() => tester.widget<ColoredBox>(find.ancestor(of:find.text('Head'),matching:find.byType(ColoredBox))).color;
    Color? background() => (tester.widget<DecoratedBox>(find.ancestor(of:find.text('Body'),matching:find.byType(DecoratedBox))).decoration as BoxDecoration).color;
    await show(phone,label:'Hi');
    expect(header(),const Color(0xffffeedd));
    expect(background(),const Color(0xffff0000));
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(colorOf('Body'),const Color(0xff800080));
    expect(colorOf('Send'),isNot(const Color(0xff008000)));
    await tester.tap(find.text('Agree'));
    await tester.pumpAndSettle();
    expect(colorOf('Send'),const Color(0xff008000));
    await show(phone,keyboard:220);
    await tester.tap(find.text('Send'));
    await tester.tap(find.text(long));
    expect([sent,picked],[1,1]);
    await show(const Size(720,320));
    expect(header(),const Color(0xff0000ff));
    expect(background(),isNull);
    expect(find.text('Agree'), findsNothing);
    expect(colorOf('Send'),const Color(0xff008000));
    await show(phone,dark:true);
    expect(header(),const Color(0xff000000));
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(colorOf('Send'),isNot(const Color(0xff008000)));
    expect(tester.takeException(),isNull);
  });
}
''';
