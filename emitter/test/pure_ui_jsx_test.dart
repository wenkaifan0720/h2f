import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/css/length.dart';
import 'package:test/test.dart';

void main() {
  test('Node round-trips explicit component provenance and callback metadata', () {
    final json = <String, dynamic>{
      'id': 'e1',
      'tag': 'div',
      'name': 'AccountRow',
      'attrs': const <String, String>{},
      'style': const {'display': 'flex', 'padding-top': '12px'},
      'component': {
        'name': 'AccountRow',
        'props': {'name': 'Checking', 'balance': r'$1,420'},
        'callbacks': ['onSelect'],
        'repeat': 'ACCOUNTS',
      },
      'callback': 'onSelect',
      'children': [
        {'text': 'Checking'},
      ],
    };
    final node = Node.fromJson(json, null);
    expect(node.component?.name, 'AccountRow');
    expect(node.component?.props['balance'], r'$1,420');
    expect(node.component?.callbacks, ['onSelect']);
    expect(node.component?.repeat, 'ACCOUNTS');
    expect(node.callback, 'onSelect');
    expect(node.isControl, isTrue);

    final serialized = node.toJson();
    expect(serialized['callback'], 'onSelect');
    expect((serialized['component'] as Map)['name'], 'AccountRow');

    final reparsed = Node.fromJson(jsonDecode(jsonEncode(serialized)) as Map<String, dynamic>, null);
    expect(reparsed.component?.name, 'AccountRow');
    expect(reparsed.callback, 'onSelect');
  });

  test('explicit JSX callback wraps a clickable div in GestureDetector', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'attrs': <String, String>{},
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'e1',
            'tag': 'div',
            'name': 'ActionCard',
            'callback': 'onSelect',
            'attrs': <String, String>{},
            'style': {'display': 'flex', 'padding-top': '12px', 'padding-bottom': '12px'},
            'children': [
              {'text': 'Open'},
            ],
          },
        ],
      },
    }, id: 'action_page');
    final dart = (Emitter(page, Tokens())..lower()).render();
    expect(dart, contains('GestureDetector('));
    expect(dart, contains('onTap: () {}'));
  });

  test('h2f convert lowers multi-screen Pure UI-JSX + Paper snippet into clean Flutter package', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_jsx_e2e_');
    try {
      final srcDir = Directory('${tmp.path}/src')..createSync(recursive: true);
      final outDir = Directory('${tmp.path}/out');
      Directory('${srcDir.path}/components').createSync(recursive: true);

      File('${srcDir.path}/components/MetricBanner.tsx').writeAsStringSync('''
export type MetricBannerProps = {
  eyebrow: string;
  value: string;
  delta: string;
};

export function MetricBanner({ eyebrow, value, delta }: MetricBannerProps) {
  return (
    <section className="flex flex-col gap-2 rounded-2xl bg-[#141624] p-4 border border-white/10">
      <span className="text-xs uppercase text-zinc-400">{eyebrow}</span>
      <div className="flex items-baseline justify-between gap-2">
        <span className="text-2xl font-bold text-white">{value}</span>
        <span className="text-sm font-semibold text-emerald-400">{delta}</span>
      </div>
    </section>
  );
}
''');

      File('${srcDir.path}/components/AccountRow.tsx').writeAsStringSync('''
export type AccountRowProps = {
  title: string;
  subtitle: string;
  amount: string;
  onSelect?: () => void;
};

export function AccountRow({ title, subtitle, amount, onSelect }: AccountRowProps) {
  return (
    <div className="flex items-center justify-between p-4 rounded-xl bg-[#141624]" onClick={onSelect}>
      <div className="flex flex-col gap-1">
        <span className="text-base font-semibold text-white">{title}</span>
        <span className="text-xs text-zinc-400">{subtitle}</span>
      </div>
      <span className="text-base font-semibold text-white whitespace-nowrap">{amount}</span>
    </div>
  );
}
''');

      File('${srcDir.path}/HomeScreen.tsx').writeAsStringSync('''
import { AccountRow } from "./components/AccountRow";
import { MetricBanner } from "./components/MetricBanner";

const ACCOUNTS = [
  { title: "Operating Checking", subtitle: "Checking · ••4821", amount: "\$1,420,580.00" },
  { title: "Treasury Reserve", subtitle: "Treasury · ••9014", amount: "\$3,000,000.00" },
  { title: "Payroll Clearing", subtitle: "Checking · ••3319", amount: "\$425,000.00" },
] as const;

export default function HomeScreen() {
  return (
    <div className="flex flex-col gap-4 p-4 min-h-screen bg-[#0B0C14] text-white">
      <MetricBanner eyebrow="Total Cash Balance" value="\$4,845,580.00" delta="+3.4%" />
      <div className="flex flex-col gap-3">
        {ACCOUNTS.map((acct) => (
          <AccountRow key={acct.title} {...acct} />
        ))}
      </div>
    </div>
  );
}
''');

      File('${srcDir.path}/ActivityScreen.tsx').writeAsStringSync('''
import { AccountRow } from "./components/AccountRow";
import { MetricBanner } from "./components/MetricBanner";

const RECENT = [
  { title: "Stripe Payout", subtitle: "Incoming · Today", amount: "+\$12,400.00" },
  { title: "AWS Cloud", subtitle: "Card · Yesterday", amount: "-\$2,180.50" },
] as const;

export default function ActivityScreen() {
  return (
    <div className="flex flex-col gap-4 p-4 min-h-screen bg-[#0B0C14] text-white">
      <MetricBanner eyebrow="30-Day Net Flow" value="+\$159,420.00" delta="+8.1%" />
      <div className="flex flex-col gap-3">
        {RECENT.map((item) => (
          <AccountRow key={item.title} {...item} />
        ))}
      </div>
    </div>
  );
}
''');

      // Bare Paper get_jsx snippet as a third screen.
      File('${srcDir.path}/PaperSnippet.jsx').writeAsStringSync('''
<div className="flex flex-col gap-3 p-4 bg-[#0B0C14] text-white" style={{ minHeight: 200 }}>
  <div className="flex items-center justify-between">
    <span className="text-lg font-semibold">Paper Export</span>
    <svg width={18} height={18} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2}>
      <path d="M5 12h14" />
    </svg>
  </div>
  <div className="rounded-xl bg-[#141624] p-4 text-sm text-zinc-300">Pure UI JSX snippet</div>
</div>
''');

      final res = await Process.run(
        Platform.resolvedExecutable,
        [
          'run',
          'bin/h2f.dart',
          'convert',
          srcDir.path,
          '--layout',
          'modular',
          '--name',
          'jsx_demo_ui',
          '-o',
          outDir.path,
        ],
        workingDirectory: Directory.current.path,
      );
      expect(res.exitCode, 0, reason: 'stdout:\n${res.stdout}\nstderr:\n${res.stderr}');
      // Clean Tailwind preflight should produce zero vendor pseudo-selector warnings.
      expect(res.stderr.toString(), isNot(contains(':-moz-focusring')));
      expect(res.stderr.toString(), isNot(contains('::-webkit-datetime-edit')));

      // Imported helpers (MetricBanner.tsx, AccountRow.tsx) must NOT become standalone screens.
      final screensDir = Directory('${outDir.path}/lib/src/screens');
      final screenFiles = screensDir
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((name) => !name.endsWith('_styles.dart'))
          .toList()
        ..sort();
      expect(screenFiles, ['activityscreen.dart', 'homescreen.dart', 'papersnippet.dart']);

      // HomeScreen should factor AccountRow into a named widget + const repeat table with GestureDetector.
      final homeCode = File('${outDir.path}/lib/src/screens/homescreen.dart').readAsStringSync();
      expect(homeCode, contains('class _AccountRow extends StatelessWidget'));
      expect(homeCode, contains('for (final accountRow in _accountRows)'));
      expect(homeCode, contains('GestureDetector('));

      // Shared stateless MetricBanner used across both screens should promote to components.dart with exact name.
      final compFile = File('${outDir.path}/lib/src/components/components.dart');
      expect(compFile.existsSync(), isTrue);
      final compCode = compFile.readAsStringSync();
      expect(compCode, contains('class MetricBanner extends StatelessWidget'));

      // Manifest lists all 3 screens cleanly.
      final manifest = jsonDecode(File('${outDir.path}/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
      expect((manifest['screens'] as List).length, 3);

      // Verify the generated Flutter package passes `flutter analyze --fatal-infos --fatal-warnings` cleanly.
      var pubGet = await Process.run('flutter', ['pub', 'get', '--offline'], workingDirectory: outDir.path);
      if (pubGet.exitCode != 0) {
        pubGet = await Process.run('flutter', ['pub', 'get'], workingDirectory: outDir.path);
      }
      expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');
      final analyze = await Process.run(
        'flutter',
        ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
        workingDirectory: outDir.path,
      );
      expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('P0.3 + P1.8 + P1.11 + P1.12: generated Flutter layout measures real Tailwind line heights, clickable inline span, forwarded children, and ExcludeSemantics', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_jsx_layout_');
    try {
      final srcFile = File('${tmp.path}/TypeAndTap.tsx')..writeAsStringSync('''
const Wrap = (props: any) => <div {...props} />;

export default function TypeAndTap({ onGo }: { onGo?: () => void }) {
  return (
    <div className="flex flex-col gap-2 p-4 bg-white text-black">
      <span className="text-sm">Small line</span>
      <span className="text-lg">Large line</span>
      <span className="text-2xl">Hero line</span>
      <p className="text-base">Before <span onClick={onGo}>Click</span> after</p>
      <div className="text-base"><span onClick={onGo}>SoleClick</span></div>
      <div className="text-base"><span className="hover:text-red-500" onClick={onGo}>HoverSole</span></div>
      <Wrap><b>Forwarded</b></Wrap>
      <div aria-hidden={true}>Decorative</div>
    </div>
  );
}
''');
      final outDir = Directory('${tmp.path}/out');
      final res = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/h2f.dart', 'convert', srcFile.path, '--name', 'tw_layout_pkg', '-o', outDir.path],
        workingDirectory: Directory.current.path,
      );
      expect(res.exitCode, 0, reason: 'stdout:\n${res.stdout}\nstderr:\n${res.stderr}');

      final screenDart = File('${outDir.path}/lib/src/typeandtap.dart').readAsStringSync();
      expect(screenDart, contains('ExcludeSemantics('));
      expect(screenDart, contains('GestureDetector('));
      expect(screenDart, contains('Forwarded'));

      final manifest = jsonDecode(File('${outDir.path}/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
      final screenClass = ((manifest['screens'] as List).single as Map)['className'] as String;

      // Write a real Flutter widget test measuring rendered line heights and tap scope.
      File('${outDir.path}/test/layout_metrics_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tw_layout_pkg/tw_layout_pkg.dart';

void main() {
  testWidgets('Tailwind text-* line heights, clickable span, forwarded child, and ExcludeSemantics', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: $screenClass(),
    ));
    await tester.pumpAndSettle();

    final smH = tester.getSize(find.text('Small line')).height;
    final lgH = tester.getSize(find.text('Large line')).height;
    final xl2H = tester.getSize(find.text('Hero line')).height;

    expect(smH, closeTo(20.0, 1.5), reason: 'text-sm height was \$smH');
    expect(lgH, closeTo(28.0, 1.5), reason: 'text-lg height was \$lgH');
    expect(xl2H, closeTo(32.0, 1.5), reason: 'text-2xl height was \$xl2H');

    // Clickable inline span renders with its own GestureDetector scoped to "Click", not the whole paragraph.
    final clickFinder = find.text('Click');
    expect(clickFinder, findsOneWidget);
    final clickGd = find.ancestor(of: clickFinder, matching: find.byType(GestureDetector));
    expect(clickGd, findsOneWidget);
    final clickRect = tester.getRect(clickGd);
    final paraFinder = find.byWidgetPredicate((w) => w is Text && (w.textSpan?.toPlainText().contains('Before') ?? false));
    expect(paraFinder, findsOneWidget);
    final paraRect = tester.getRect(paraFinder);
    expect(clickRect.width, lessThan(paraRect.width));

    // Sole clickable span inside a full-width 390px div must ALSO stay content-sized,
    // NOT stretching its GestureDetector across the full 390px block width.
    final soleFinder = find.text('SoleClick');
    expect(soleFinder, findsOneWidget);
    final soleGd = find.ancestor(of: soleFinder, matching: find.byType(GestureDetector));
    expect(soleGd, findsOneWidget);
    final soleRect = tester.getRect(soleGd);
    expect(soleRect.width, lessThan(180.0), reason: 'sole clickable span detector stretched to \${soleRect.width}px');
    expect(soleRect.contains(Offset(340, soleRect.center.dy)), isFalse);

    // Hover-styled sole clickable span must ALSO stay content-sized (not 390px) AND preserve its hover owner.
    final hoverFinder = find.text('HoverSole');
    expect(hoverFinder, findsOneWidget);
    final hoverGd = find.ancestor(of: hoverFinder, matching: find.byType(GestureDetector));
    expect(hoverGd, findsOneWidget);
    final hoverRect = tester.getRect(hoverGd);
    expect(hoverRect.width, lessThan(180.0), reason: 'hover clickable span detector stretched to \${hoverRect.width}px');
    expect(hoverRect.contains(Offset(340, hoverRect.center.dy)), isFalse);
    expect(find.ancestor(of: hoverFinder, matching: find.byType(MouseRegion)), findsWidgets);

    // Forwarded children render visibly (non-zero height) and ExcludeSemantics wraps aria-hidden.
    expect(find.text('Forwarded'), findsOneWidget);
    expect(tester.getSize(find.text('Forwarded')).height, greaterThan(10));
    expect(
      find.ancestor(of: find.text('Decorative'), matching: find.byType(ExcludeSemantics)),
      findsOneWidget,
    );
  });
}
''');

      var pubGet = await Process.run('flutter', ['pub', 'get', '--offline'], workingDirectory: outDir.path);
      if (pubGet.exitCode != 0) {
        pubGet = await Process.run('flutter', ['pub', 'get'], workingDirectory: outDir.path);
      }
      expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

      final ftest = await Process.run(
        'flutter',
        ['test', '--no-pub', 'test/layout_metrics_test.dart'],
        workingDirectory: outDir.path,
      );
      expect(ftest.exitCode, 0, reason: 'flutter test failed:\n${ftest.stdout}\n${ftest.stderr}');
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('P0.1 + P1.13 + P2.5: directory discovery enforces symlink confinement, Babel barrel/cycle graph, and --html-only', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_jsx_cli_disc_');
    try {
      // 1) P0.1: symlinked non-UTF-8 file outside scanned directory fails confinement before reading.
      final outsideBin = File('${tmp.path}/outside.tsx')..writeAsBytesSync([0xFF, 0xFE, 0x00, 0x80]);
      final symDir = Directory('${tmp.path}/sym_site')..createSync();
      File('${symDir.path}/Home.tsx').writeAsStringSync('export default () => <div>Home</div>;');
      Link('${symDir.path}/BadLink.tsx').createSync(outsideBin.path);
      final symRes = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/h2f.dart', 'convert', symDir.path, '-o', '${tmp.path}/out_sym'],
        workingDirectory: Directory.current.path,
      );
      expect(symRes.exitCode, isNot(0));
      expect(symRes.stderr.toString(), contains('resolves outside'));
      expect(symRes.stderr.toString(), isNot(contains('FormatException')));

      // 2) P1.13: comments & import type keep Settings, barrel skips Tile, side-effect skips data helper.
      final graphDir = Directory('${tmp.path}/graph_site')..createSync();
      Directory('${graphDir.path}/components').createSync();
      File('${graphDir.path}/components/Tile.tsx').writeAsStringSync('export const Tile = () => <div>Tile</div>;');
      File('${graphDir.path}/components/index.ts').writeAsStringSync('export { Tile } from "./Tile";');
      File('${graphDir.path}/data.tsx').writeAsStringSync('export const VAL = 1;');
      File('${graphDir.path}/Settings.tsx').writeAsStringSync(
        'export type SettingsProps = { a?: string }; export default function Settings() { return <div>Settings</div>; }',
      );
      File('${graphDir.path}/Home.tsx').writeAsStringSync('''
// import Settings from "./Settings";
import type { SettingsProps } from "./Settings";
import { Tile } from"./components";
import "./data";
export default function Home(_p: SettingsProps) { return <Tile />; }
''');
      final graphOut = '${tmp.path}/out_graph';
      final graphRes = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/h2f.dart', 'convert', graphDir.path, '--name', 'graph_pkg', '-o', graphOut],
        workingDirectory: Directory.current.path,
      );
      expect(graphRes.exitCode, 0, reason: 'stdout:\n${graphRes.stdout}\nstderr:\n${graphRes.stderr}');
      final graphManifest = jsonDecode(File('$graphOut/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
      final graphIds = [for (final s in graphManifest['screens'] as List) (s as Map)['id'] as String]..sort();
      expect(graphIds, ['Home', 'Settings']);

      // 3) P1.13: cyclic JSX modules beside an HTML file fail with a cycle error instead of disappearing.
      final cycDir = Directory('${tmp.path}/cyc_site')..createSync();
      File('${cycDir.path}/index.html').writeAsStringSync('<!doctype html><html><body><div>Hi</div></body></html>');
      File('${cycDir.path}/A.tsx').writeAsStringSync('import { B } from "./B"; export const A = () => <B />;');
      File('${cycDir.path}/B.tsx').writeAsStringSync('import { A } from "./A"; export const B = () => <A />;');
      final cycRes = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/h2f.dart', 'convert', cycDir.path, '-o', '${tmp.path}/out_cyc'],
        workingDirectory: Directory.current.path,
      );
      expect(cycRes.exitCode, isNot(0));
      expect(cycRes.stderr.toString(), contains('circular JSX module import'));

      // 4) P2.5: mixed HTML + stateful React directory (plus in-root fallback.html -> app.tsx symlink
      //    and unrelated external assets symlink) fails by default, succeeds with --html-only.
      final mixDir = Directory('${tmp.path}/mix_site')..createSync();
      final outsideAssets = Directory('${tmp.path}/outside_assets')..createSync();
      File('${outsideAssets.path}/logo.txt').writeAsStringSync('outside');
      File('${mixDir.path}/index.html').writeAsStringSync('<!doctype html><html><body><div>Static</div></body></html>');
      File('${mixDir.path}/app.tsx').writeAsStringSync(
        'import { useState } from "react"; export default function App() { const [n] = useState(0); return <div>{n}</div>; }',
      );
      Link('${mixDir.path}/fallback.html').createSync('${mixDir.path}/app.tsx');
      Link('${mixDir.path}/assets').createSync(outsideAssets.path);
      final mixFail = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/h2f.dart', 'convert', mixDir.path, '-o', '${tmp.path}/out_mix_fail'],
        workingDirectory: Directory.current.path,
      );
      expect(mixFail.exitCode, isNot(0));
      final mixOut = '${tmp.path}/out_mix_ok';
      final mixOk = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/h2f.dart', 'convert', mixDir.path, '--html-only', '--name', 'mix_pkg', '-o', mixOut],
        workingDirectory: Directory.current.path,
      );
      expect(mixOk.exitCode, 0, reason: 'stdout:\n${mixOk.stdout}\nstderr:\n${mixOk.stderr}');
      final mixManifest = jsonDecode(File('$mixOut/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
      expect((mixManifest['screens'] as List).length, 1);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('CSS Values 4 calc(infinity * 1px) lowers Tailwind v4 rounded-full into 9999 pill radii safely', () {
    // Generic parseLen rejects unbounded infinite lengths so width/padding never emit Infinity or bogus 9999px.
    expect(parseLen('calc(infinity * 1px)'), isNull);
    expect(parseLen('calc(-infinity * 1px)'), isNull);
    expect(parseLen('calc(0 * infinity * 1px)'), isNull);
    // Bounded math expressions using infinity / pi still resolve cleanly everywhere.
    expect(parseLen('min(calc(infinity * 1px), 24px)')?.px, closeTo(24.0, 1e-6));
    expect(parseLen('clamp(8px, calc(infinity * 1px), 20px)')?.px, closeTo(20.0, 1e-6));
    expect(parseLen('calc(pi * 10px)')?.px, closeTo(31.415926, 1e-4));

    // parseRadiusLen maps +infinity to the 9999px pill sentinel and clamps -infinity to 0px.
    expect(parseRadiusLen('calc(infinity * 1px)')?.px, 9999.0);
    expect(parseRadiusLen('calc(infinity * 16px)')?.px, 9999.0);
    expect(parseRadiusLen('calc(-infinity * 1px)')?.px, 0.0);
    expect(parseRadiusLen('calc(0 * infinity * 1px)'), isNull);

    // End-to-end emission of a Tailwind v4 rounded-full avatar & pill button emits BorderRadius(9999).
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'attrs': <String, String>{},
        'style': {'display': 'flex', 'column-gap': '12px'},
        'children': [
          {
            'id': 'e1',
            'tag': 'div',
            'attrs': <String, String>{},
            'style': {
              'display': 'flex',
              'width': '40px',
              'height': '40px',
              'background-color': 'rgb(99, 102, 241)',
              'border-top-left-radius': 'calc(infinity * 1px)',
              'border-top-right-radius': 'calc(infinity * 1px)',
              'border-bottom-right-radius': 'calc(infinity * 1px)',
              'border-bottom-left-radius': 'calc(infinity * 1px)',
            },
            'children': [
              {'text': 'JD'},
            ],
          },
          {
            'id': 'e2',
            'tag': 'button',
            'attrs': <String, String>{},
            'style': {
              'display': 'inline-flex',
              'padding-top': '8px',
              'padding-bottom': '8px',
              'padding-left': '16px',
              'padding-right': '16px',
              'background-color': 'rgb(184, 74, 39)',
              'border-top-left-radius': 'calc(infinity * 1px)',
              'border-top-right-radius': 'calc(infinity * 1px)',
              'border-bottom-right-radius': 'calc(infinity * 1px)',
              'border-bottom-left-radius': 'calc(infinity * 1px)',
            },
            'children': [
              {'text': 'Reserve'},
            ],
          },
        ],
      },
    }, id: 'rounded_full_page');

    final dart = (Emitter(page, Tokens())..lower()).render();
    expect(dart, contains('.all(.circular(9999))'));
    expect(dart, isNot(contains('Infinity')));
  });

  test('AAT trak table applies CoreText tracking additively to letterSpacing without disabling ligatures', () {
    // Minimal valid SFNT binary with `head` (upem = 2048) and AAT `trak`
    // (track 0.0: 15pt -> -32 FUnits, 32pt -> +26 FUnits, matching SFNS.ttf).
    Uint8List makeTrackedFont() {
      const headOff = 12 + 2 * 16; // 44
      const headLen = 54;
      const trakOff = 100;
      const trakLen = 40;
      final b = ByteData(trakOff + trakLen);
      b.setUint32(0, 0x00010000);
      b.setUint16(4, 2); // 2 tables: head, trak
      b.setUint32(12, 0x68656164); // 'head'
      b.setUint32(20, headOff);
      b.setUint32(24, headLen);
      b.setUint32(28, 0x7472616B); // 'trak'
      b.setUint32(36, trakOff);
      b.setUint32(40, trakLen);
      b.setUint16(headOff + 18, 2048); // head.unitsPerEm
      b.setUint32(trakOff, 0x00010000); // version 1.0
      b.setUint16(trakOff + 4, 0); // format 0
      b.setUint16(trakOff + 6, 12); // horizOffset
      b.setUint16(trakOff + 12, 1); // nTracks
      b.setUint16(trakOff + 14, 2); // nSizes
      b.setUint32(trakOff + 16, 28); // sizeTableOffset
      b.setInt32(trakOff + 20, 0); // track 0.0
      b.setUint16(trakOff + 26, 36); // valueOffset
      b.setInt32(trakOff + 28, 15 * 65536);
      b.setInt32(trakOff + 32, 32 * 65536);
      b.setInt16(trakOff + 36, -32);
      b.setInt16(trakOff + 38, 26);
      return b.buffer.asUint8List();
    }

    final tmp = Directory.systemTemp.createTempSync('h2f_aat_trak_');
    try {
      final fontFile = File('${tmp.path}/tracked_mock.ttf')..writeAsBytesSync(makeTrackedFont());
      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'fonts': [
          {'family': '.SF NS', 'file': fontFile.path, 'weight': '400', 'style': 'normal'},
        ],
        'root': {
          'id': 'e0',
          'tag': 'div',
          'attrs': <String, String>{},
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'body_copy',
              'tag': 'p',
              'attrs': <String, String>{},
              'style': {'display': 'block'},
              'text': {'font-family': '".SF NS"', 'font-size': '15px', 'font-weight': '400'},
              'children': [
                {'text': 'Body copy'},
              ],
            },
            {
              'id': 'hero_num',
              'tag': 'h1',
              'attrs': <String, String>{},
              'style': {'display': 'block'},
              'text': {
                'font-family': '".SF NS"',
                'font-size': '32px',
                'font-weight': '600',
                'letter-spacing': '-1.6px',
              },
              'children': [
                {'text': r'$12,846,291.40'},
              ],
            },
          ],
        },
      }, id: 'aat_trak');

      final dart = (Emitter(page, Tokens())..lower()).render();
      // 15px: -32 / 2048 * 15 = -0.2344px, without disabling ligatures.
      expect(dart, contains('letterSpacing: -0.2344'));
      // 32px: -1.6 + (26 / 2048 * 32 = +0.40625) = -1.1938px.
      expect(dart, contains('letterSpacing: -1.1938'));
      expect(dart, isNot(contains("FontFeature('liga', 0),],), child: SingleChildScrollView")));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('BlinkMacSystemFont and system-ui load .SF NS ahead of later bundled fallback families on macOS', () {
    if (!File('/System/Library/Fonts/SFNS.ttf').existsSync()) return;
    final tmp = Directory.systemTemp.createTempSync('h2f_sysui_prio_');
    try {
      final fallbackFile = File('${tmp.path}/Fallback.ttf')..writeAsBytesSync(List.filled(64, 7));
      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'fonts': [
          {'family': 'Helvetica Neue', 'file': fallbackFile.path, 'weight': '400', 'style': 'normal'},
        ],
        'root': {
          'id': 'e0',
          'tag': 'div',
          'attrs': <String, String>{},
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'e1',
              'tag': 'p',
              'attrs': <String, String>{},
              'style': {'display': 'block'},
              'text': {
                'font-family': '-apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif',
                'font-size': '16px',
                'font-weight': '500',
              },
              'children': [
                {'text': 'Treasury'},
              ],
            },
            {
              'id': 'e2',
              'tag': 'p',
              'attrs': <String, String>{},
              'style': {'display': 'block'},
              'text': {
                'font-family': 'Inter, system-ui, sans-serif',
                'font-size': '13px',
                'font-weight': '600',
              },
              'children': [
                {'text': 'Pulse'},
              ],
            },
          ],
        },
      }, id: 'sysui_prio');

      expect(page.fonts.any((f) => f.loadFamily == '.SF NS'), isTrue);
      final dart = (Emitter(page, Tokens())..lower()).render();
      expect(dart, contains("fontFamily: '.SF NS'"));
      expect(dart, isNot(contains("fontFamily: 'Inter'")));
      expect(dart, isNot(contains("fontFamily: '-apple-system'")));
      expect(dart, isNot(contains("fontFamily: 'system-ui'")));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
