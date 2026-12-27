/// Regression graphs and generated Flutter packages for state and animation
/// lowering. Each HTML example is run under both layout policies.
@Timeout(Duration(minutes: 6))
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:test/test.dart';

import '../tool/source_lint.dart' as lint;
import 'wave26c_support.dart';

Page _page(String name, [Map<String, bool> boxes = const {}]) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root',
    'tag': 'body',
    'style': {'display': 'block'},
    'children': [
      for (final MapEntry(:key, :value) in boxes.entries)
        {
          'id': key,
          'tag': 'input',
          'attrs': {'type': 'checkbox', 'id': key, if (value) 'checked': ''},
          'style': {'display': 'none'},
          'children': [],
        },
    ],
  },
}, id: name);

Call _use(String name, [Map<String, X> args = const {}]) => Call(name, named: args, ctorConst: false);
Call _column(List<X> items) => _use('Column', {'children': ListX(items)});
Call _box(X width) => _use('SizedBox', {'width': width});
Call _text(X label) => Call('Text', pos: [label]);
Call _toggle(String owner, X child) =>
    _use('StateToggle', {'toggle': Lit.string('$owner:checked'), 'action': Lit.string('toggle'), 'child': child});
Call _read(String owner, X base, X on, [X? dark]) => Call(
  'context.stateOf',
  pos: [
    Lit.string(owner),
    base,
    MapX(['$owner:checked', if (dark != null) 'scheme:dark $owner:checked'], [on, ?dark]),
  ],
  ctorConst: false,
);

Call _frames(X begin, X end, {X? key, X? paused, X? base, bool eased = false}) => Call(
  'context.keyframes',
  pos: [
    key ?? Lit.string('anim:tile'),
    base ?? begin,
    ListX(const [Lit('0'), Lit('1')]),
    ListX([begin, end]),
    if (eased) ListX(const [Lit('Curves.ease'), Lit('null')]),
  ],
  named: {'paused': ?paused},
  ctorConst: false,
);

String _finish(PostStateGraphForTest graph) {
  graph
    ..lowerHomes()
    ..emitter.finishLowering();
  expect(graph.emitter.verifyIr(), isEmpty);
  return graph.emitter.render();
}

PostStateGraphForTest _owners({required bool selector, bool reverse = false}) {
  final id = Lit.string('one');
  final call = _use('_Panel', {'id': id});
  final second = selector
      ? Sel('wide', const Param('context.isDark'), call, call, renames: const {'one': 'two'}, otherOn: reverse)
      : _use('_B', {'target': Lit.string('two')});
  return PostStateGraphForTest(
    _page(selector ? 'branches' : 'forwarding', {'one': false, 'two': true}),
    _column([
      for (final name in ['one', 'two']) _toggle(name, _text(Lit.string(name))),
      if (!selector && !reverse) call,
      second,
      if (!selector && reverse) call,
    ]),
    defs: [
      IrDef(
        '_Panel',
        _box(_read('sw', const Lit('4'), const Lit('77'))),
        params: const [('id', 'String')],
        owners: const {'sw': 'id'},
      ),
      if (!selector)
        IrDef(
          '_B',
          call,
          params: const [('target', 'String')],
          subst: {id: const Param('target')},
          owners: const {'one': 'target'},
        ),
    ],
  );
}

PostStateGraphForTest _scheme(bool swap) {
  final bound = Lit('10'), literal = Lit('10');
  final light = _use('SizedBox', {'width': swap ? literal : bound, 'height': bound});
  final dark = _use('SizedBox', {'width': swap ? bound : literal, 'height': const Lit('20')});
  return PostStateGraphForTest(
    _page('dimensions'),
    _use('_Switch', {'side': const Lit('99')}),
    defs: [
      IrDef(
        '_Switch',
        _toggle('sw', _read('sw', _use('SizedBox.shrink'), light, dark)),
        params: const [('side', 'double')],
        subst: {bound: const Param('side')},
      ),
    ],
  );
}

PostStateGraphForTest _tweens() {
  X sample(bool eased) {
    Call track(X a, X b) => _frames(a, b, eased: eased);
    Call between(String a, String b) => track(Lit(a), Lit(b));
    Call style(String size) => Call('TextStyle', named: {'fontSize': Lit(size, k: double.tryParse(size) != null)});
    Call decoration(String color) => Call('BoxDecoration', named: {'color': Lit(color)});
    return _column([
      _use('Opacity', {'opacity': between('0.1', '1.0')}),
      _use('ColoredBox', {'color': between('Color(0xFF000000)', 'Color(0xFFFFFFFF)')}),
      _use('Align', {'alignment': between('Alignment.topLeft', 'Alignment.bottomRight')}),
      _use('FractionalTranslation', {'translation': between('Offset.zero', 'Offset(1, 1)')}),
      _use('Padding', {'padding': between('EdgeInsets.zero', 'EdgeInsets.all(2)')}),
      _use('ClipRRect', {'borderRadius': between('BorderRadius.zero', 'BorderRadius.circular(4)')}),
      _use('SizedBox.fromSize', {'size': between('Size.zero', 'Size(2, 3)')}),
      _box(Then(between('Rect.zero', 'Rect.fromLTWH(0, 0, 3, 4)'), '.width')),
      _use('ConstrainedBox', {'constraints': between('BoxConstraints()', 'BoxConstraints.tightFor(width: 4)')}),
      _use('DecoratedBox', {'decoration': track(decoration('Color(0xFF000000)'), decoration('Color(0xFFFFFFFF)'))}),
      Call('Text', pos: [Lit.string('label')], named: {'style': track(style('12'), style('18'))}),
      Call(
        'Text',
        pos: [Lit.string('_controller _track1')],
        named: {'style': track(style('context.isDark ? 14.0 : 12.0'), style('18'))},
      ),
      _use('Transform', {'transform': between('Matrix4.identity()', 'Matrix4.rotationZ(0.1)')}),
    ]);
  }

  return PostStateGraphForTest(
    _page('families'),
    _column([sample(true), _use('_Inner'), _use('_Inner')]),
    defs: [IrDef('_Inner', sample(false))],
  )..animate('anim:tile', owner: 'tile');
}

PostStateGraphForTest _records({required bool escape}) =>
    PostStateGraphForTest(
      _page('records'),
      _column([
        ForX(
          'row',
          const Lit('_rows'),
          _column([
            _text(Then(const Param('row'), '.label')),
            if (escape)
              _text(const Lit('((({String id, String label}) x) => x.id)(row)', k: false))
            else
              _text(const Lit("((String row) => row)('row')", k: false)),
          ]),
        ),
      ]),
    )..addData('_rows', '({String id, String label})', [
      for (final id in ['a', 'b']) RecordX([('id', Lit.string(id)), ('label', Lit.string('X'))]),
    ]);

PostStateGraphForTest _sharedSwitch(String kind) {
  final call = _use('_Switch');
  return PostStateGraphForTest(
    _page('multiple', {'sw': false}),
    _column(switch (kind) {
      'loop' => [ForX.repeat(2, call)],
      'wrapper' => [_use('_Outer'), _use('_Outer')],
      _ => [call, call],
    }),
    defs: [
      IrDef(
        '_Switch',
        _toggle(
          'sw',
          _use('SizedBox', {'width': _read('sw', const Lit('10'), const Lit('20')), 'height': const Lit('30')}),
        ),
      ),
      if (kind == 'wrapper') IrDef('_Outer', call),
    ],
  );
}

PostStateGraphForTest _dependencies() {
  final ink = Lit('Color(0xFF111111)');
  Call chip(String value) => _use('_Chip', {'tone': Lit('Color($value)'), 'id': Lit.string('unused')});
  X color(String value) => Then(chip(value), '.tone');
  Call paint(X tone) => Call('BoxDecoration', named: {'color': tone});
  return PostStateGraphForTest(
    _page('dependencies', {'sw': false}),
    _column([
      _toggle('sw', _text(Lit.string('switch'))),
      _use('DecoratedBox', {
        'decoration': _frames(paint(color('0xFF222222')), paint(color('0xFFEEEEEE')), base: paint(color('0xFF333333'))),
        'child': _box(const Lit('3')),
      }),
      _use('DecoratedBox', {
        'decoration': _frames(
          paint(_read('sw', ink, const Lit('Color(0xFF444444)'))),
          paint(const Lit('Color(0xFFCCCCCC)')),
        ),
        'child': _box(const Lit('5')),
      }),
    ]),
    defs: [
      IrDef(
        '_Chip',
        _use('ColoredBox', {'color': ink}),
        params: const [('tone', 'Color'), ('id', 'String')],
        subst: {ink: const Param('tone')},
      ),
    ],
  )..animate('anim:tile', owner: 'tile');
}

PostStateGraphForTest _dynamic() {
  final select = Sel('', const Param('alt'), Lit.string('anim:a'), Lit.string('anim:b'));
  return PostStateGraphForTest(
      _page('variable'),
      _column([
        for (final alt in [true, false])
          _use('_Bar', {'alt': Lit('$alt'), 'name': Lit.string(alt ? 'anim:a' : 'anim:b')}),
      ]),
      defs: [
        IrDef(
          '_Bar',
          _column([
            for (final key in [select, const Param('name')])
              _use('Opacity', {
                'opacity': _frames(const Lit('0.1'), const Lit('1.0'), key: key, paused: const Lit('true')),
              }),
          ]),
          params: const [('alt', 'bool'), ('name', 'String')],
        ),
      ],
    )
    ..animate('anim:a', owner: 'a')
    ..animate('anim:b', owner: 'b', duration: 700, delay: 80);
}

PostStateGraphForTest _captured() {
  final initial = Lit('Alignment.topLeft');
  final amount = Lit('0.25');
  return PostStateGraphForTest(
    _page('captured'),
    _column([
      for (final side in ['Alignment.topLeft', 'Alignment.topRight'])
        _use('_Bound', {'origin': Lit(side), 'amount': const Lit('0.5')}),
      ForX(
        'alpha',
        TypedListX('double', const [Lit('0.1'), Lit('0.2')]),
        _use('Opacity', {'opacity': _frames(const Param('alpha'), const Lit('1.0'))}),
      ),
    ]),
    defs: [
      IrDef(
        '_Bound',
        _use('Align', {
          'alignment': _frames(initial, const Lit('Alignment.bottomCenter')),
          'child': _use('Opacity', {'opacity': _frames(amount, const Lit('1.0'))}),
        }),
        params: const [('origin', 'Alignment'), ('amount', 'double')],
        subst: {initial: const Param('origin'), amount: const Param('amount')},
      ),
    ],
  )..animate('anim:tile', owner: 'tile');
}

const _pivot =
    '.tile{width:120px;height:80px;transform:rotate(0.1turn);transform-origin:0% 0%;animation:swing 1s infinite}'
    '@keyframes swing{from{transform-origin:0% 0%}to{transform-origin:100% 100%}}';
const _pause = '.panel:hover .bar{animation-play-state:paused}';
const _blur =
    '.bar{display:block;width:80px;height:30px;filter:blur(0px);animation:wave 1s infinite}'
    '@keyframes wave{from{filter:blur(0px)}to{filter:blur(4px)}}';
String _panels(int count, {bool durations = false}) => [
  for (var i = 1; i <= count; i++)
    '<section class=panel><span class=bar ${durations ? 'style="animation-duration:${i}s"' : ''}>Row $i</span></section>',
].join();

final _html = {
  'pivot': htmlPage('<div class=tile>Hi</div>', css: _pivot),
  'hoverpivot': htmlPage('<div class=tile>Hi</div>', css: '$_pivot.tile:hover{animation-play-state:paused}'),
  'manypivots': htmlPage('<div class=tile>Hi</div>' * 3, css: '$_pivot.tile{animation-timing-function:linear}'),
  'panels': htmlPage(
    '<section class=panel><div class=bar><details><summary>Hello</summary>Details</details></div></section>' * 2,
    css:
        '.bar{width:120px;height:80px;filter:blur(0px);animation:swing 1s infinite}$_pause'
        '@keyframes swing{from{filter:blur(0px)}to{filter:blur(2px)}}',
  ),
  for (final n in [2, 3, 4]) 'blur$n': htmlPage(_panels(n), css: '$_blur$_pause'),
  'unpaused': htmlPage(_panels(4), css: _blur),
  'durations': htmlPage(
    _panels(4, durations: true),
    css:
        '.bar{display:block;width:80px;height:30px;opacity:0.3;animation:wave 1s infinite}$_pause'
        '@keyframes wave{from{opacity:0.3}to{opacity:0.9}}',
  ),
  'literal': htmlPage(
    '<section class=panel><span class=bar>_controller _track1</span></section>',
    css:
        '.bar{display:block;text-decoration:underline;animation:swing 1s infinite}$_pause'
        '@keyframes swing{from{text-decoration:underline}to{text-decoration:line-through}}',
  ),
  'samexf': htmlPage(
    '<div class=a>Hello</div>',
    css:
        '.a{width:120px;height:80px;transform:rotate(0.1turn);animation:w 1s infinite}'
        '.a:hover{transform:rotate(0.2turn)}@keyframes w{to{transform:rotate(0.3turn)}}',
  ),
  'track': htmlPage(
    '<div class=b><span class=t>Hello</span></div>',
    css: '.b{width:20px;height:40px;animation:w 1s infinite}.b:hover .t{color:red}@keyframes w{to{width:200px}}',
  ),
  'animcard': htmlPage(
    '<div class=card><span>Card</span></div>' * 3,
    css: '.card{width:100px;height:40px;animation:w 1s infinite}@keyframes w{to{width:180px}}',
  ),
};

void _compile(List<Page> pages, LayoutPolicy policy) => inTempDir((dir) {
  const name = 'keyframe_tests';
  writePackage(
    pages,
    dir.path,
    name: name,
    options: Options(plain: true, foldRepeats: true, verifyIr: true, layoutPolicy: policy),
  );
  final manifest = jsonDecode(File('${dir.path}/h2f_manifest.json').readAsStringSync()) as Map;
  final classes = [for (final screen in manifest['screens'] as List) screen['className'] as String];
  final cases = [for (final (i, page) in pages.indexed) "  '${page.id}': ${classes[i]}(),"];
  final imports = <String>[];
  for (final graph in [
    _tweens(),
    _dynamic(),
    _captured(),
    _records(escape: true),
    _dependencies(),
    _owners(selector: false),
    _owners(selector: true),
    _sharedSwitch('wrapper'),
    _scheme(false),
  ]) {
    final code = _finish(graph);
    final id = graph.emitter.page.id;
    File('${dir.path}/lib/$id.dart').writeAsStringSync(code);
    imports.add("import 'package:$name/$id.dart';");
    cases.add("  '$id': ${graph.emitter.screenClass}(),");
  }
  final code = Directory('${dir.path}/lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .map((f) => f.readAsStringSync())
      .join('\n');
  expect(code, isNot(contains('context.keyframes(')));
  expect(code, isNot(contains('CssStates(')));
  expect(code, contains("'_controller _track1'"));
  for (final type in [
    'double',
    'Color?',
    'AlignmentGeometry?',
    'Offset',
    'EdgeInsetsGeometry',
    'Size?',
    'Rect?',
    'BorderRadius?',
    'BoxConstraints',
    'Decoration',
    'TextStyle',
    'Matrix4',
  ]) {
    expect(code, contains('TweenSequenceItem<$type>'));
  }
  File('${dir.path}/test/keyframes_test.dart')
    ..createSync(recursive: true)
    ..writeAsStringSync('''
import 'package:css_box/runtime.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$name/$name.dart';
${imports.join('\n')}

const screens = <String, Widget>{
${cases.join('\n')}
};
$_checks
''');

  void flutter(List<String> args) {
    final run = Process.runSync(flutterBin, args, workingDirectory: dir.path);
    expect(run.exitCode, 0, reason: 'flutter ${args.join(' ')}\n${run.stdout}${run.stderr}');
  }

  flutter(['pub', 'get']);
  flutter(['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings']);
  flutter(['test', '--no-pub', '-r', 'expanded', 'test/keyframes_test.dart']);
});

const _checks = r'''
void main() {
  testWidgets('animation timelines and state stay with their owner', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    Future<void> show(String id, {Brightness scheme = Brightness.light}) async {
      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr,
        child: MediaQuery(data: MediaQueryData(size: const Size(390,844), platformBrightness: scheme),
          child: screens[id]!)));
      await tester.pump();
    }
    List<KeyframeDriver> drivers() => tester.widgetList<KeyframeDriver>(find.byType(KeyframeDriver)).toList();
    List<String> blurs() => [for (final w in tester.widgetList<ImageFiltered>(find.byType(ImageFiltered))) w.imageFilter.toString()];

    await show('pivot');
    AlignmentGeometry? pivot() => tester.widget<Transform>(find.byType(Transform).first).alignment;
    final start = pivot();
    await tester.pump(const Duration(milliseconds: 500));
    expect(pivot(), isNot(start));

    for (final n in [2,3,4]) {
      await show('blur$n');
      final initial = blurs();
      expect(initial, hasLength(n));
      await tester.pump(const Duration(milliseconds: 800));
      expect(blurs().first, isNot(initial.first));
      for (int i = 1; i <= n; i++) {
        expect(find.text('Row $i'), findsOneWidget);
      }
    }
    await show('panels');
    expect(drivers(), hasLength(2));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(300, 300));
    await mouse.moveTo(const Offset(24, 10));
    await tester.pump();
    expect(drivers().map((d) => d.paused), [true, false]);
    final before = blurs();
    await tester.pump(const Duration(milliseconds: 400));
    expect(blurs().first, before.first);
    expect(blurs().last, isNot(before.last));
    await mouse.moveTo(const Offset(300, 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(blurs().first, isNot(before.first));
    await mouse.removePointer();
    await tester.tapAt(const Offset(24, 10));
    await tester.pump();
    expect(find.text('Details'), findsOneWidget);
    await tester.tapAt(const Offset(24, 90));
    await tester.pump();
    expect(find.text('Details'), findsNWidgets(2));

    await show('durations');
    expect(drivers().map((d) => d.duration.inMilliseconds), [1000, 2000, 3000, 4000]);
    await show('literal');
    expect(find.text('_controller _track1'), findsOneWidget);
    await show('variable');
    expect(drivers().map((d) => d.duration.inMilliseconds), [200, 200, 700, 700]);
    expect(drivers().map((d) => d.delay.inMilliseconds), [0, 0, 80, 80]);
    expect(drivers().every((d) => d.paused), isTrue);
    await show('samexf');
    await show('track');
    await show('animcard');
    List<double?> widths() => tester.widgetList<SizedBox>(find.byType(SizedBox)).map((b) => b.width).toList();
    await show('forwarding');
    expect(widths(), [4, 77]);
    await tester.tap(find.text('one'));
    await tester.pump();
    expect(widths(), [77, 77]);
    await show('branches');
    expect(widths(), [77]);
    await show('branches', scheme: Brightness.dark);
    expect(widths(), [4]);
    await show('multiple');
    expect(widths(), [10, 10]);
    await tester.tap(find.byType(SizedBox).first);
    await tester.pump();
    expect(widths(), [20, 20]);
    await tester.tap(find.byType(SizedBox).last);
    await tester.pump();
    expect(widths(), [10, 10]);
    await show('captured');
    expect(tester.widgetList<Align>(find.byType(Align)).map((a) => a.alignment), [Alignment.topLeft, Alignment.topRight]);
    expect(tester.widgetList<Opacity>(find.byType(Opacity)).map((a) => a.opacity), [0.5, 0.5, 0.1, 0.2]);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widgetList<Opacity>(find.byType(Opacity)).map((a) => a.opacity),
      [for (final value in [0.75, 0.75, 0.55, 0.6]) closeTo(value, 1e-9)]);
    await show('dimensions');
    await tester.tap(find.byType(GestureDetector).first);
    await tester.pump();
    Size dimensions() {
      final box = tester.widget<SizedBox>(find.byType(SizedBox).last);
      return Size(box.width!, box.height!);
    }
    expect(dimensions(), const Size(99,99));
    await show('dimensions', scheme: Brightness.dark);
    expect(dimensions(), const Size(10,20));
  });
}
''';

void main() {
  test('source lint rejects writes and torn-off mutators on shared child collections', () async {
    final dir = Directory.systemTemp.createTempSync('h2f_collections_');
    try {
      final fixture = File('${dir.path}/example.dart')
        ..writeAsStringSync('''
class Call { final named = <String, int>{}; }
class ListX { final items = <int>[]; }
class RecordX { final fields = <int>[]; }
class MapX { final keys = <int>[]; }
void change(Call call, ListX list, RecordX record, MapX map) {
  call.named['child'] = 1;
  call.named..remove('child');
  list.items.clear();
  final alias = record.fields;
  alias[0]++;
  final write = map.keys.add;
  write(1);
  final copy = {...call.named};
  copy['child'] = 0;
}
''');
      final errors = await lint.lintIrMutations(dir, [fixture]);
      expect(errors, hasLength(5));
      for (final operation in [
        'Call.named[]=',
        'Call.named.remove',
        'ListX.items.clear',
        'RecordX.fields[]=',
        'MapX.keys.add',
      ]) {
        expect(errors, contains(contains(operation)));
      }
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('failure to close one owner publishes neither the screen rewrite nor animation definitions', () {
    final screen = _box(_frames(const Lit('10'), const Lit('20')));
    final body = _box(_frames(const Lit('30'), const Lit('40')));
    final graph = PostStateGraphForTest(
      _page('rollback'),
      screen,
      defs: [
        IrDef('_Broken', body, params: const [('side', 'double')], subst: {Lit('30'): const Param('side')}),
      ],
    )..animate('anim:tile', owner: 'tile');
    expect(graph.lowerKeyframes, throwsStateError);
    expect(graph.tree, same(screen));
    expect(graph.definition('_Broken').body, same(body));
    expect(graph.animationBodies, isEmpty);
  });

  test('moving a context-dependent tween into build preserves visible track names', () {
    final code = _finish(_tweens());
    expect(code, contains('final track1Tween ='));
    expect(code, contains("Text('_controller _track1'"));
    expect(code, isNot(contains("Text('anim track1Tween'")));
  });

  for (final reverse in [false, true]) {
    test('a call shared by the screen and a forwarding definition, reverse=$reverse', () {
      final graph = _owners(selector: false, reverse: reverse)
        ..lowerHomes()
        ..lowerCssStates();
      expect(graph.tree.render(), contains('_Panel(checked: _oneChecked)'));
      expect(graph.tree.render(), contains('_B(checked: _twoChecked)'));
      expect(graph.definition('_B').body.render(), contains('_Panel(checked: checked)'));
      expect(graph.emitter.verifyIr(), isEmpty);
    });

    test('the renamed selector arm has its own notifier, reverse=$reverse', () {
      final graph = _owners(selector: true, reverse: reverse)
        ..lowerHomes()
        ..lowerCssStates();
      final screen = graph.tree.render();
      final first = screen.indexOf('_Panel(checked: _oneChecked)');
      final second = screen.indexOf('_Panel(checked: _twoChecked)');
      expect(first, isNonNegative, reason: screen);
      expect(second, isNonNegative, reason: screen);
      expect(first > second, reverse);
    });

    test('a second bound height cannot mask a lost width, swap=$reverse', () {
      final graph = _scheme(reverse)..lowerCssStates();
      final d = graph.definition('_Switch');
      final choices = <Call>[];
      walkTree(d.body, (node) {
        if (node is Call && node.name == darkScheme) choices.add(node);
        return true;
      });
      final arms = choices.single.pos.cast<Call>();
      final side = (graph.tree as Call).named['side']! as Lit;
      int number(X x) => int.parse((d.subst.containsKey(x) ? side : x as Lit).code);
      expect(
        [for (final arm in arms) (number(arm.named['width']!), number(arm.named['height']!))],
        [(reverse ? 10 : 99, 99), (reverse ? 99 : 10, 20)],
      );
    });
  }

  for (final kind in ['direct', 'loop', 'wrapper']) {
    test('a toggle shared by two instances is not a local bool ($kind)', () {
      final graph = _sharedSwitch(kind)..lowerCssStates();
      final body = graph.definition('_Switch').body.render();
      expect(body, contains('swChecked.value'));
      expect(body, isNot(contains('setState(')));
    });
  }

  test('whole-record arguments retain the schema even beside a field read', () {
    final graph = _records(escape: true)..lowerCssStates();
    final row = graph.repeatData['_rows']!.first as RecordX;
    expect(row.fields.map((f) => f.$1), ['id', 'label']);
  });

  test('a projected field and shadowed binder still allow pruning', () {
    final graph = _records(escape: false)..lowerCssStates();
    final row = graph.repeatData['_rows']!.first as RecordX;
    expect(row.fields.map((f) => f.$1), ['label']);
  });

  test('only an unindexed loop with no free reads becomes a repeat', () {
    final graph =
        PostStateGraphForTest(
            _page('loops'),
            _column([
              for (final index in [null, '', 'idx'])
                ForX('item', const Lit('_items'), _text(Lit.string('item')), indexBinder: index),
              ForX('item', const Lit('_items'), _text(const Param('item'))),
              ForX('item', const Lit('_items'), _text(const Lit(r"'$item'", k: false))),
            ]),
          )
          ..addData('_items', 'String', [Lit.string('first'), Lit.string('other')])
          ..lowerCssStates();
    final loops = ((graph.tree as Call).named['children']! as ListX).items.cast<ForX>();
    expect(loops.map((f) => f.count), [2, 2, null, null, null]);
    expect(loops[2].indexBinder, 'idx');
  });

  test('tone hoisting leaves a shared call bound to its original owner', () {
    final ink = Lit('Color(0xFFAA0000)');
    final other = Lit('Color(0xFF0000AA)');
    Call card(X a) => _use('CardDemo', {'a': a, 'b': other, 'c': other});
    final first = card(ink);
    final ref = Ref(_use('SizedBox.shrink'), call: first, hint: 'card', forced: false);
    final page = _page('tones');
    final graph =
        PostStateGraphForTest(
          page,
          _column([
            ref,
            card(ink),
            card(other),
            card(other),
            _use('_Panel', {'ink': const Lit('Color(0xFF000000)')}),
          ]),
          origins: {ref: page.root},
          defs: [
            IrDef(
              '_Panel',
              _column([
                first,
                _use('ColoredBox', {'color': ink}),
              ]),
              params: const [('ink', 'Color')],
              subst: {ink: const Param('ink')},
            ),
          ],
        )..hoistSharedTones(
          IrDef('CardDemo', _use('SizedBox.shrink'), params: const [('a', 'Color'), ('b', 'Color'), ('c', 'Color')]),
        );
    expect(graph.tones, hasLength(2));
    expect(first.named['a'], same(ink));
    final panel = graph.definition('_Panel');
    expect(panel.body.render(panel.context), contains('CardDemo(a: ink,'));
    final screenRef = ((graph.tree as Call).named['children']! as ListX).items.first as Ref;
    expect(screenRef, isNot(same(ref)), reason: 'copy the screen use');
    expect(graph.originOf(screenRef), same(page.root));
    expect(screenRef.call!.render(), contains('a: _cardDemoTone.a'));
  });
  test('lifted track values participate in call pruning and inherited state reads', () {
    final code = _finish(_dependencies());
    expect(code, isNot(contains("id: 'unused'")));
    expect(code, contains('_Chip(tone:'));
    final anim = code.substring(code.indexOf('class _TileAnim '));
    expect(anim, isNot(contains('_state.')));
    expect(anim, contains('Scope.of(context).swChecked'));
  });

  test('Flutter analyzes and compiles the HTML and synthetic animation packages', () {
    withPages(_html, (pages) {
      for (final policy in [LayoutPolicy.chromeExact, LayoutPolicy.responsive]) {
        _compile(pages, policy);
      }
    });
  });
}
