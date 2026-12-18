import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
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
      <span className="text-base font-semibold text-white">{amount}</span>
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
}
