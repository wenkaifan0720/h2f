import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

Page _readHtml(String html, Directory tmp, {String id = 'page', List<int>? widths}) {
  final htmlFile = File('${tmp.path}/$id.html')..writeAsStringSync(html);
  final outDir = '${tmp.path}/ir_$id';
  final args = [
    'run',
    '../reader/src/cli.ts',
    htmlFile.path,
    '-o',
    outDir,
    if (widths != null) ...['--widths', widths.join(',')],
  ];
  final r = Process.runSync('bun', args, workingDirectory: Directory.current.path);
  if (r.exitCode != 0) fail('reader failed (${r.exitCode}): ${r.stderr}');
  final pageJson = Directory(outDir)
      .listSync(recursive: true)
      .whereType<File>()
      .firstWhere((f) => f.path.endsWith('/page.json') || f.path.endsWith('page.json'));
  return Page.fromJson(jsonDecode(pageJson.readAsStringSync()) as Map<String, dynamic>, id: id);
}

void main() {
  test('X.visitChildren and X.mapChildren cover all AST subclasses and preserve metadata + identity', () {
    final tokens = Tokens();
    final leaf = const Lit('1');
    final replacement = const Lit('2');
    X swapLeaf(X x) => identical(x, leaf) ? replacement : x;

    // 1. Leaves: Lit, Param, Tap
    for (final node in <X>[leaf, const Param('p'), const Tap('e1', 'tap')]) {
      final visited = <X>[];
      node.visitChildren(visited.add);
      expect(visited, isEmpty);
      expect(identical(node.mapChildren((c) => c), node), isTrue);
    }

    // 2. Call (preserves why, sourceNode, ctorConst, hostCall)
    final src = Object();
    final call = Call('Box', pos: [leaf], named: {'a': const Lit('3')}, ctorConst: false, hostCall: true)
      ..why = 'reason'
      ..sourceNode = src;
    final callKids = <X>[];
    call.visitChildren(callKids.add);
    expect(callKids.length, 2);
    expect(identical(call.mapChildren((c) => c), call), isTrue);
    final callMapped = call.mapChildren(swapLeaf) as Call;
    expect(callMapped.pos.single, same(replacement));
    expect(callMapped.why, 'reason');
    expect(callMapped.sourceNode, same(src));
    expect(callMapped.ctorConst, isFalse);
    expect(callMapped.hostCall, isTrue);

    // 3. Sel (subclass of Call; preserves attr, renames, otherOn, why, sourceNode)
    final sel = Sel('selected', const Param('flag'), leaf, const Lit('0'), renames: {'a': 'b'}, otherOn: true)
      ..why = 'sel-why'
      ..sourceNode = src;
    final selKids = <X>[];
    sel.visitChildren(selKids.add);
    expect(selKids.length, 3);
    final selMapped = sel.mapChildren(swapLeaf);
    expect(selMapped, isA<Sel>());
    final sm = selMapped as Sel;
    expect(sm.attr, 'selected');
    expect(sm.renames, {'a': 'b'});
    expect(sm.otherOn, isTrue);
    expect(sm.on, same(replacement));
    expect(sm.why, 'sel-why');
    expect(sm.sourceNode, same(src));

    // 4. ListX (preserves flexOrder), TypedListX (preserves elementType), MapX (preserves keys)
    final list = ListX([leaf, const Lit('9')], flexOrder: [(1, 0), (2, 1)]);
    final listMapped = list.mapChildren(swapLeaf) as ListX;
    expect(listMapped.flexOrder, [(1, 0), (2, 1)]);
    expect(listMapped.items.first, same(replacement));

    final typed = TypedListX('int', [leaf]);
    final typedMapped = typed.mapChildren(swapLeaf);
    expect(typedMapped, isA<TypedListX>());
    expect((typedMapped as TypedListX).elementType, 'int');
    expect(typedMapped.items.single, same(replacement));

    final map = MapX([':hover'], [leaf]);
    final mapMapped = map.mapChildren(swapLeaf);
    expect(mapMapped, isA<MapX>());
    expect((mapMapped as MapX).keys, [':hover']);
    expect(mapMapped.items.single, same(replacement));

    // 5. Pick, Cond (disjointTags + emitterOwned), ForX (indexBinder), RecordX
    final pick = Pick([(0, leaf), (768, const Lit('3'))], tokens);
    final pickMapped = pick.mapChildren(swapLeaf) as Pick;
    expect(pickMapped.runs.first.$2, same(replacement));

    final tag = Object();
    final cond = Cond('flag', leaf, disjointTags: [(tag, 1)], emitterOwned: true);
    final condMapped = cond.mapChildren(swapLeaf) as Cond;
    expect(condMapped.item, same(replacement));
    expect(condMapped.disjointTags, [(tag, 1)]);
    expect(condMapped.emitterOwned, isTrue);

    final forX = ForX('row', const Lit('rows'), leaf, indexBinder: 'idx');
    final forKids = <X>[];
    forX.visitChildren(forKids.add);
    expect(forKids.length, 2);
    final forMapped = forX.mapChildren(swapLeaf) as ForX;
    expect(forMapped.body, same(replacement));
    expect(forMapped.indexBinder, 'idx');

    final rec = RecordX([('x', leaf), ('y', const Lit('0'))]);
    final recMapped = rec.mapChildren(swapLeaf) as RecordX;
    expect(recMapped.fields.first.$2, same(replacement));

    // 6. Then, Fn, Named, Tok, Ref
    final thenX = Then(leaf, '.toDouble()');
    expect((thenX.mapChildren(swapLeaf) as Then).target, same(replacement));

    final fnX = Fn('context', leaf);
    expect((fnX.mapChildren(swapLeaf) as Fn).body, same(replacement));

    final namedX = Named('card', leaf);
    expect((namedX.mapChildren(swapLeaf) as Named).inner, same(replacement));

    final tok = Tok(tokens, 'd', leaf, use: 'gap', cssVar: '--gap');
    final tokMapped = tok.mapChildren(swapLeaf) as Tok;
    expect(tokMapped.value, same(replacement));
    expect(tokMapped.use, 'gap');
    expect(tokMapped.cssVar, '--gap');

    final ref = Ref(leaf, hint: 'box', forced: true, name: 'Box', id: 'e7', extractable: false, pinned: true, paintBoundary: true);
    final refMapped = ref.mapChildren(swapLeaf) as Ref;
    expect(refMapped.body, same(replacement));
    expect(refMapped.hint, 'box');
    expect(refMapped.forced, isTrue);
    expect(refMapped.id, 'e7');
    expect(refMapped.extractable, isFalse);
    expect(refMapped.pinned, isTrue);
    expect(refMapped.paintBoundary, isTrue);
  });

  test('BackdropFilter inside conditional state subtree blocks DecoratedBox+ClipRRect Container fusion', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_w3_backdrop_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final page = _readHtml('''<!doctype html>
<html><head><style>
  body { margin: 0; }
  #toggle { display: none; }
  .card { position: relative; width: 240px; height: 140px; border-radius: 16px; background: #1e293b; overflow: hidden; }
  .glass { display: none; width: 200px; height: 80px; background: rgba(255,255,255,0.2); backdrop-filter: blur(8px); }
  #toggle:checked ~ .card .glass { display: block; }
</style></head>
<body>
  <input id="toggle" type="checkbox">
  <label for="toggle">Show Glass</label>
  <div class="card"><div class="glass">Frost</div></div>
</body></html>''', tmp, id: 'backdrop_cond');

    final e = Emitter(page, Tokens(), options: const Options());
    e.lower();
    final code = e.render();
    expect(code, anyOf(contains('BackdropFilter'), contains('ClippedBackdropBlur')));
    // Must keep explicit ClipRRect rather than fusing DecoratedBox+ClipRRect into Container(clipBehavior: ...).
    expect(code, contains('ClipRRect('));
    expect(code, isNot(contains('clipBehavior: .antiAlias')));
  });

  test('800 independent :hover rows emit linearly without quadratic blowup', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_w3_hover800_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final buf = StringBuffer('''<!doctype html><html><head><style>
      body { margin: 0; }
      .row { padding: 8px 12px; background: #ffffff; border: 1px solid #e2e8f0; border-radius: 8px; }
      .row:hover { background: #eff6ff; border-color: #3b82f6; }
    </style></head><body><div>''');
    for (var i = 0; i < 800; i++) {
      buf.write('<div class="row">Row $i</div>');
    }
    buf.write('</div></body></html>');
    final page = _readHtml(buf.toString(), tmp, id: 'hover800');

    final sw = Stopwatch()..start();
    final e = Emitter(page, Tokens(), options: const Options());
    e.lower();
    final code = e.render();
    sw.stop();

    expect(code, contains('Row 0'));
    expect(code, contains('Row 799'));
    // Must stay fast well below the old 9.9s O(N^2) runtime.
    expect(sw.elapsedMilliseconds, lessThan(6000), reason: '800 hover rows took ${sw.elapsedMilliseconds}ms');
  });

  test('150 deeply nested flex containers split safely and pass flutter analyze & test', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_w3_depth150_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final open = List.filled(150, '<div style="display:flex;padding:1px">').join();
    final close = List.filled(150, '</div>').join();
    final page = _readHtml(
      '<!doctype html><html><head><style>body{margin:0}</style></head><body>$open<span>Deep Leaf</span>$close</body></html>',
      tmp,
      id: 'deep_flex',
    );

    final outDir = '${tmp.path}/deep_pkg';
    final converted = writePackage([page], outDir, name: 'deep_pkg');
    final emitter = converted.emitted.emitters.single;
    expect(emitter.stats.maxBuildDepth, lessThanOrEqualTo(64));
    expect(emitter.stats.widgets, greaterThanOrEqualTo(4));

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: outDir);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'], workingDirectory: outDir);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
    final testRun = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: outDir);
    expect(testRun.exitCode, 0, reason: '${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('ListenableBuilder hoists invariant child subtree and multi-width smoke test includes breakpoints + dark mode', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_w3_child_smoke_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final page = _readHtml('''<!doctype html>
<html><head><style>
  body { margin: 0; padding: 16px; font-family: sans-serif; background: #ffffff; color: #0f172a; }
  #tog { display: none; }
  .box { padding: 16px; background: #ffffff; border-radius: 12px; border: 1px solid #cbd5e1; }
  #tog:checked ~ .box { background: #dbeafe; border-color: #2563eb; }
  .cols { display: grid; grid-template-columns: 1fr; gap: 12px; }
  @media (min-width: 768px) { .cols { grid-template-columns: 1fr 1fr; } }
  @media (prefers-color-scheme: dark) { body { background: #0f172a; color: #f8fafc; } }
</style></head>
<body>
  <input id="tog" type="checkbox">
  <label for="tog">Toggle Box</label>
  <div class="box">
    <div class="cols">
      <div><strong>Static Title</strong><p>Invariant body one</p></div>
      <div><strong>Second Title</strong><p>Invariant body two</p></div>
    </div>
  </div>
</body></html>''', tmp, id: 'hoist_smoke', widths: [390, 768, 1280]);

    final outDir = '${tmp.path}/hoist_pkg';
    writePackage([page], outDir, name: 'hoist_pkg');

    // Verify ListenableBuilder hoists the invariant child via `child:` + `builder: (context, child) =>`.
    final screenSrc = File('$outDir/lib/src/hoist_smoke.dart').readAsStringSync();
    expect(screenSrc, contains('ListenableBuilder('));
    expect(screenSrc, contains('builder: (context, child) =>'));

    // Verify generated screens_test.dart checks 390, declared breakpoint 768, 1440, and light/dark brightness.
    final smokeSrc = File('$outDir/test/screens_test.dart').readAsStringSync();
    expect(smokeSrc, contains('Size(390, 844)'));
    expect(smokeSrc, contains('Size(768, 844)'));
    expect(smokeSrc, contains('Size(1440, 900)'));
    expect(smokeSrc, contains('Brightness.dark'));

    final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: outDir);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final analyze = Process.runSync(_flutter, ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'], workingDirectory: outDir);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
    final testRun = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: outDir);
    expect(testRun.exitCode, 0, reason: '${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
