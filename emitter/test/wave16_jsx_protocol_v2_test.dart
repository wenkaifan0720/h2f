import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// Reads a Pure UI-JSX entry file into an IR [Page] via `reader/src/cli.ts`.
Future<Page> _readJsxPage(String filePath, {required String siteRoot, required String id}) async {
  final repoRoot = Directory.current.parent.path;
  final irDir = Directory.systemTemp.createTempSync('h2f_wave16_ir_');
  try {
    final res = await Process.run(
      'bun',
      ['src/cli.ts', filePath, '-o', irDir.path, '--site-root', siteRoot],
      workingDirectory: '$repoRoot/reader',
    );
    if (res.exitCode != 0) {
      throw StateError('reader cli failed (${res.exitCode}):\nstdout: ${res.stdout}\nstderr: ${res.stderr}');
    }
    final pageFile = File('${irDir.path}/$id/page.json');
    final parsed = jsonDecode(pageFile.readAsStringSync()) as Map<String, dynamic>;
    return Page.fromJson(parsed, id: id);
  } finally {
    if (irDir.existsSync()) irDir.deleteSync(recursive: true);
  }
}

/// Runs `flutter pub get --offline` (falling back to online) and
/// `flutter analyze --no-pub --fatal-infos --fatal-warnings` on [pkgDir].
Future<void> _expectFlutterAnalyzeClean(String pkgDir) async {
  var pubGet = await Process.run('flutter', ['pub', 'get', '--offline'], workingDirectory: pkgDir);
  if (pubGet.exitCode != 0) {
    pubGet = await Process.run('flutter', ['pub', 'get'], workingDirectory: pkgDir);
  }
  expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');
  final analyze = await Process.run(
    'flutter',
    ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
    workingDirectory: pkgDir,
  );
  expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');
}

void main() {
  test('ComponentMeta v2 decodes old IR cleanly and round-trips chain, itemOf, slot, and sourceModule', () {
    // Old IR with only name/props/callbacks/repeat still decodes with clean defaults.
    final legacy = ComponentMeta.fromJson({
      'name': 'MetricTile',
      'props': {'label': 'MRR'},
      'callbacks': ['onTap'],
      'repeat': 'METRICS',
    });
    expect(legacy.name, 'MetricTile');
    expect(legacy.chain, isEmpty);
    expect(legacy.itemOf, isNull);
    expect(legacy.slot, isNull);
    expect(legacy.sourceModule, isNull);

    // Full v2 metadata round-trips losslessly.
    final v2 = ComponentMeta.fromJson({
      'name': 'PricingCard',
      'chain': ['PricingCard', 'GlassCard'],
      'props': {'title': 'Pro', 'price': r'$29', 'featured': true},
      'callbacks': ['onSelect'],
      'repeat': 'PLANS',
      'itemOf': 'PLANS:0',
      'slot': 'footer',
      'sourceModule': 'components/PricingCard.tsx',
    });
    expect(v2.name, 'PricingCard');
    expect(v2.chain, ['PricingCard', 'GlassCard']);
    expect(v2.itemOf, 'PLANS:0');
    expect(v2.slot, 'footer');
    expect(v2.sourceModule, 'components/PricingCard.tsx');

    final reparsed = ComponentMeta.fromJson(jsonDecode(jsonEncode(v2.toJson())) as Map<String, dynamic>);
    expect(reparsed.toJson(), v2.toJson());
  });

  test('variants nextSelf local animation patch preserves Node.component and Node.callback', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'keyframes': {
        'pulse': [
          {
            'offset': 0,
            'style': {'opacity': '1'},
          },
          {
            'offset': 1,
            'style': {'opacity': '0.5'},
          },
        ],
      },
      'root': {
        'id': 'e0',
        'tag': 'div',
        'attrs': <String, String>{},
        'style': {'display': 'flex', 'flex-direction': 'column', 'padding-top': '16px'},
        'children': [
          {
            'id': 'e1',
            'tag': 'div',
            'name': 'PulseButton',
            'callback': 'onPulse',
            'component': {
              'name': 'PulseButton',
              'props': {'label': 'Start'},
              'callbacks': ['onPulse'],
            },
            'attrs': <String, String>{},
            'style': {
              'display': 'flex',
              'padding-top': '12px',
              'padding-bottom': '12px',
              'padding-left': '16px',
              'padding-right': '16px',
              'background-color': 'rgb(79, 70, 229)',
              'animation-name': 'pulse',
              'animation-duration': '1s',
              'animation-iteration-count': 'infinite',
            },
            'text': {'color': 'rgb(255, 255, 255)', 'font-size': '14px'},
            'children': [
              {'text': 'Start'},
            ],
          },
        ],
      },
    }, id: 'anim_cb_screen');

    final dart = (Emitter(page, Tokens())..lower()).render();
    // Local keyframe patch (`nextSelf`) must NOT drop `callback` (`TapAction` + `onPulse`).
    expect(dart, contains('TapAction('));
    expect(dart, contains('final VoidCallback? onPulse;'));
    expect(dart, contains('onTap: () => onPulse?.call()'));
  });

  test('Outer>Inner wrapper chain, prop-value-matched params, array pipelines, and component-scoped VoidCallback? lifting', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave16_inner_');
    try {
      final srcDir = Directory('${tmp.path}/src')..createSync(recursive: true);
      Directory('${srcDir.path}/components').createSync(recursive: true);

      File('${srcDir.path}/components/GlassCard.tsx').writeAsStringSync('''
export function GlassCard({ children, onClick }: { children?: any; onClick?: () => void }) {
  return (
    <div className="flex flex-col gap-2 rounded-2xl bg-[#141624] p-4 border border-white/10" onClick={onClick}>
      {children}
    </div>
  );
}
''');

      File('${srcDir.path}/components/PricingCard.tsx').writeAsStringSync('''
import { GlassCard } from "./GlassCard";

export function PricingCard({
  title,
  price,
  accent,
  onSelect,
}: {
  title: string;
  price: string;
  accent: string;
  onSelect?: () => void;
}) {
  return (
    <GlassCard onClick={onSelect}>
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <div className="h-2.5 w-2.5 rounded-full" style={{ backgroundColor: accent }} />
          <span className="text-base font-semibold text-white">{title}</span>
        </div>
        <span className="text-xs font-bold text-indigo-300">PLAN</span>
      </div>
      <span className="text-2xl font-bold text-white">{price}</span>
    </GlassCard>
  );
}
''');

      final entry = File('${srcDir.path}/PricingScreen.tsx')..writeAsStringSync('''
import { PricingCard } from "./components/PricingCard";

const PLANS = [
  { id: "a", title: "Starter", price: "\$0", accent: "#60a5fa", active: true },
  { id: "b", title: "Pro", price: "\$29", accent: "#34d399", active: true },
  { id: "c", title: "Enterprise", price: "\$99", accent: "#f472b6", active: true },
  { id: "d", title: "Archived", price: "\$1", accent: "#9ca3af", active: false },
];

export default function PricingScreen({
  onPickStarter,
  onPickPro,
  onPickEnterprise,
}: {
  onPickStarter?: () => void;
  onPickPro?: () => void;
  onPickEnterprise?: () => void;
}) {
  const active = PLANS.filter((p) => p.active).slice(0, 3);
  return (
    <div className="flex flex-col gap-3 p-4 bg-[#0B0C14]">
      <div className="flex flex-col gap-3">
        {PLANS.filter((p) => p.active).slice(0, 3).map((plan, idx) => (
          <PricingCard
            key={plan.id}
            title={plan.title}
            price={plan.price}
            accent={plan.accent}
            onSelect={idx === 0 ? onPickStarter : idx === 1 ? onPickPro : onPickEnterprise}
          />
        ))}
      </div>
    </div>
  );
}
''');

      final page = await _readJsxPage(entry.path, siteRoot: srcDir.path, id: 'PricingScreen');
      final outDir = Directory('${tmp.path}/pkg');
      writePackage([page], outDir.path, name: 'pricing_pkg', options: const Options(splitStyles: true));

      final code = File('${outDir.path}/lib/src/pricingscreen.dart').readAsStringSync();
      // 1. Outer domain component `PricingCard` wins over inner `GlassCard`.
      expect(code, contains('class _PricingCard extends StatelessWidget'));
      expect(code, isNot(contains('class _GlassCard')));
      // 2. Prop-value-matched Dart parameter names (`title`, `price`, `accent`) instead of `text`, `textAlt`.
      expect(code, contains('final String title;'));
      expect(code, contains('final String price;'));
      expect(code, contains('final Color accent;'));
      expect(code, isNot(contains('final String text;')));
      expect(code, isNot(contains('textAlt')));
      // 3. Component-scoped `VoidCallback? onSelect` lifted onto `_PricingCard` AND caller handlers forwarded.
      expect(code, contains('final VoidCallback? onSelect;'));
      expect(code, contains('onTap: () => onSelect?.call()'));
      expect(code, contains('onSelect: onPickStarter'));
      expect(code, contains('onSelect: onPickPro'));
      expect(code, contains('onSelect: onPickEnterprise'));

      await _expectFlutterAnalyzeClean(outDir.path);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('data-h2f-slot lifts mandatory (icon, children) and optional (footer) JSX slots to Widget / Widget? params', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave16_slots_');
    try {
      final srcDir = Directory('${tmp.path}/src')..createSync(recursive: true);
      final entry = File('${srcDir.path}/SlotScreen.tsx')..writeAsStringSync('''
function FeatureCard({
  title,
  icon,
  footer,
  children,
}: {
  title: string;
  icon: any;
  footer?: any;
  children: any;
}) {
  return (
    <div className="flex flex-col gap-3 rounded-2xl bg-[#141624] p-4 border border-white/10">
      <div className="flex items-center gap-2">
        {icon}
        <span className="text-base font-semibold text-white">{title}</span>
      </div>
      {children}
      {footer}
    </div>
  );
}

export default function SlotScreen() {
  return (
    <div className="flex flex-col gap-4 p-4 bg-[#0B0C14]">
      <FeatureCard
        title="Fast Builds"
        icon={
          <svg width={20} height={20} viewBox="0 0 24 24" fill="none" stroke="#34d399" strokeWidth={2}>
            <path d="M5 12h14" />
          </svg>
        }
        footer={<div className="rounded-lg bg-indigo-600 px-3 py-1 text-xs font-semibold text-white">Upgrade</div>}
      >
        <span className="text-sm text-zinc-400">Zero cold starts.</span>
      </FeatureCard>
      <FeatureCard
        title="Safe Types"
        icon={<div className="w-5 h-5 rounded-full bg-indigo-500" />}
      >
        <div className="flex items-center gap-2">
          <span className="text-xs text-emerald-400">100%</span>
          <span className="text-sm text-zinc-400">Sound null safety</span>
        </div>
      </FeatureCard>
    </div>
  );
}
''');

      final page = await _readJsxPage(entry.path, siteRoot: srcDir.path, id: 'SlotScreen');
      final outDir = Directory('${tmp.path}/pkg');
      writePackage([page], outDir.path, name: 'slot_pkg', options: const Options(splitStyles: true));

      final code = File('${outDir.path}/lib/src/slotscreen.dart').readAsStringSync();
      expect(code, contains('class _FeatureCard extends StatelessWidget'));
      expect(code, contains('final String title;'));
      expect(code, contains('final Widget icon;'));
      expect(code, contains('final Widget child;'));
      expect(code, contains('final Widget? footer;'));
      expect(code, contains('if (footer != null)'));
      expect(code, contains('footer!'));

      await _expectFlutterAnalyzeClean(outDir.path);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('Cross-screen component.name unification (featured true vs false), callback-only promotion, and Options.splitComponents (modular & flat)', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave16_cross_split_');
    try {
      final srcDir = Directory('${tmp.path}/src')..createSync(recursive: true);
      Directory('${srcDir.path}/components').createSync(recursive: true);

      File('${srcDir.path}/components/PricingCard.tsx').writeAsStringSync('''
export function PricingCard({
  title,
  price,
  featured = false,
  onSelect,
}: {
  title: string;
  price: string;
  featured?: boolean;
  onSelect?: () => void;
}) {
  return (
    <div
      className={
        featured
          ? "flex flex-col gap-2 rounded-2xl bg-[#1E1B4B] p-5 border-2 border-indigo-400"
          : "flex flex-col gap-2 rounded-2xl bg-[#141624] p-5 border border-white/10"
      }
      onClick={onSelect}
    >
      {featured ? <span className="text-xs font-bold text-indigo-300">MOST POPULAR</span> : null}
      <span className="text-lg font-bold text-white">{title}</span>
      <span className="text-2xl font-bold text-emerald-400">{price}</span>
    </div>
  );
}
''');

      File('${srcDir.path}/components/MetricTile.tsx').writeAsStringSync('''
export function MetricTile({ label, metric }: { label: string; metric: string }) {
  return (
    <div className="flex flex-col gap-1 rounded-xl bg-[#141624] p-4 border border-white/10">
      <span className="text-xs uppercase text-zinc-400">{label}</span>
      <span className="text-xl font-bold text-white">{metric}</span>
    </div>
  );
}
''');

      final screenAFile = File('${srcDir.path}/ScreenA.tsx')..writeAsStringSync('''
import { PricingCard } from "./components/PricingCard";
import { MetricTile } from "./components/MetricTile";

export default function ScreenA() {
  return (
    <div className="flex flex-col gap-4 p-4 bg-[#0B0C14]">
      <MetricTile label="Active Users" metric="12,480" />
      <PricingCard title="Pro Plan" price="\$29/mo" featured={true} />
    </div>
  );
}
''');

      final screenBFile = File('${srcDir.path}/ScreenB.tsx')..writeAsStringSync('''
import { PricingCard } from "./components/PricingCard";
import { MetricTile } from "./components/MetricTile";

export default function ScreenB() {
  return (
    <div className="flex flex-col gap-4 p-4 bg-[#0B0C14]">
      <MetricTile label="Conversion" metric="4.8%" />
      <PricingCard title="Starter Plan" price="\$0/mo" featured={false} />
    </div>
  );
}
''');

      final pageA = await _readJsxPage(screenAFile.path, siteRoot: srcDir.path, id: 'ScreenA');
      final pageB = await _readJsxPage(screenBFile.path, siteRoot: srcDir.path, id: 'ScreenB');

      // 1. Modular layout with Options.splitComponents: true (and default factorInteractiveComponents: false!)
      final modDir = Directory('${tmp.path}/pkg_modular');
      writePackage(
        [pageA, pageB],
        modDir.path,
        name: 'modular_split_pkg',
        options: const Options(
          layout: PackageLayout.modular,
          splitStyles: true,
          splitComponents: true,
          factorInteractiveComponents: false,
        ),
      );

      final pricingFile = File('${modDir.path}/lib/src/components/pricing_card.dart');
      final metricFile = File('${modDir.path}/lib/src/components/metric_tile.dart');
      final barrelFile = File('${modDir.path}/lib/src/components/components.dart');
      final helpersFile = File('${modDir.path}/lib/src/components/helpers.dart');
      expect(pricingFile.existsSync(), isTrue);
      expect(metricFile.existsSync(), isTrue);
      expect(barrelFile.existsSync(), isTrue);
      // No local runtime helpers needed -> helpers.dart must NOT be emitted.
      expect(helpersFile.existsSync(), isFalse);

      final pricingCode = pricingFile.readAsStringSync();
      expect(pricingCode, contains('class PricingCard extends StatelessWidget'));
      expect(pricingCode, contains('final bool featured;'));
      expect(pricingCode, contains('final String title;'));
      expect(pricingCode, contains('final String price;'));
      expect(pricingCode, contains('final VoidCallback? onSelect;'));
      expect(pricingCode, contains('TapAction('));

      final metricCode = metricFile.readAsStringSync();
      expect(metricCode, contains('class MetricTile extends StatelessWidget'));
      expect(metricCode, contains('final String label;'));
      expect(metricCode, contains('final String metric;'));

      final barrelCode = barrelFile.readAsStringSync();
      expect(barrelCode, contains("export 'metric_tile.dart';"));
      expect(barrelCode, contains("export 'pricing_card.dart';"));

      final screenACode = File('${modDir.path}/lib/src/screens/screena.dart').readAsStringSync();
      final screenBCode = File('${modDir.path}/lib/src/screens/screenb.dart').readAsStringSync();
      expect(screenACode, contains('PricingCard('));
      expect(screenACode, contains('featured: true'));
      expect(screenACode, contains('final VoidCallback? onSelect;'));
      expect(screenBCode, contains('PricingCard('));
      expect(screenBCode, contains('featured: false'));
      expect(screenBCode, contains('final VoidCallback? onSelect;'));

      await _expectFlutterAnalyzeClean(modDir.path);

      // 2. Flat layout with Options.splitComponents: true keeps import 'components.dart' working cleanly!
      final flatDir = Directory('${tmp.path}/pkg_flat');
      writePackage(
        [pageA, pageB],
        flatDir.path,
        name: 'flat_split_pkg',
        options: const Options(
          layout: PackageLayout.flat,
          splitStyles: true,
          splitComponents: true,
        ),
      );
      expect(File('${flatDir.path}/lib/src/components/pricing_card.dart').existsSync(), isTrue);
      expect(File('${flatDir.path}/lib/src/components/metric_tile.dart').existsSync(), isTrue);
      expect(File('${flatDir.path}/lib/src/components/components.dart').existsSync(), isTrue);
      expect(
        File('${flatDir.path}/lib/src/components.dart').readAsStringSync(),
        contains("export 'components/components.dart';"),
      );
      await _expectFlutterAnalyzeClean(flatDir.path);

      // 3. Default Options.splitComponents: false remains single-file components.dart (100% backward compatible).
      final defaultDir = Directory('${tmp.path}/pkg_default');
      writePackage(
        [pageA, pageB],
        defaultDir.path,
        name: 'default_nosplit_pkg',
        options: const Options(splitStyles: true),
      );
      expect(File('${defaultDir.path}/lib/src/components.dart').existsSync(), isTrue);
      expect(File('${defaultDir.path}/lib/src/components/pricing_card.dart').existsSync(), isFalse);
      await _expectFlutterAnalyzeClean(defaultDir.path);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('Regression #1: outer component protects inner <nav> callbacks and never leaks stale subst params or steals sibling callback names', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave16_reg1_');
    try {
      final srcDir = Directory('${tmp.path}/src')..createSync(recursive: true);
      final entry = File('${srcDir.path}/TransfersScreen.tsx')..writeAsStringSync('''
function AppHeader({
  onNavigate,
  onAction,
}: {
  onNavigate?: () => void;
  onAction?: () => void;
}) {
  return (
    <header className="flex flex-wrap items-center justify-between gap-3 pb-4 border-b border-white/10 bg-[#0B0C14]">
      <div className="flex items-center gap-3">
        <div className="w-9 h-9 rounded-xl bg-indigo-600 flex items-center justify-center">
          <span className="text-sm font-bold text-white">R</span>
        </div>
        <div className="flex flex-col">
          <span className="text-base font-bold text-white">Ride Dispatch</span>
          <span className="text-xs text-zinc-400">SoMa to SFO Terminal 2</span>
        </div>
      </div>
      <nav className="flex items-center gap-1 rounded-full bg-[#141624] p-1 border border-white/10">
        <button className="px-3 py-1.5 rounded-full text-xs font-medium text-zinc-300" onClick={onNavigate}>
          Where to
        </button>
        <button className="px-3 py-1.5 rounded-full text-xs font-medium text-white bg-indigo-600" onClick={onNavigate}>
          Ride Tiers
        </button>
        <button className="px-3 py-1.5 rounded-full text-xs font-medium text-zinc-300" onClick={onNavigate}>
          Saved Places
        </button>
      </nav>
      <button className="px-4 py-2 rounded-full text-xs font-semibold text-white bg-emerald-600" onClick={onAction}>
        Book Ride
      </button>
    </header>
  );
}

export default function TransfersScreen() {
  return (
    <div className="flex flex-col gap-6 p-6 bg-[#0B0C14]">
      <AppHeader />
      <div className="rounded-2xl bg-[#141624] p-5 border border-white/10">
        <span className="text-sm text-zinc-300">Active route summary</span>
      </div>
    </div>
  );
}
''');

      final page = await _readJsxPage(entry.path, siteRoot: srcDir.path, id: 'TransfersScreen');
      final outDir = Directory('${tmp.path}/pkg');
      writePackage(
        [page],
        outDir.path,
        name: 'reg1_header_pkg',
        options: const Options(layout: PackageLayout.modular, splitStyles: true, splitComponents: true),
      );

      final code = File('${outDir.path}/lib/src/screens/transfersscreen.dart').readAsStringSync();
      // No leaked undefined callback identifiers (`onNavigate`, `onAction`, `navPillOnNavigate`).
      expect(code, isNot(contains('onTap: onNavigate')));
      expect(code, isNot(contains('onTap: onAction')));
      expect(code, isNot(contains('navPillOnNavigate')));
      await _expectFlutterAnalyzeClean(outDir.path);

      // Variant B: when callers DO pass callbacks, duplicate `onNavigate` buttons inside `<nav>`
      // must NOT steal the sibling `onAction` callback name.
      final wiredEntry = File('${srcDir.path}/WiredTransfersScreen.tsx')..writeAsStringSync('''
${entry.readAsStringSync().replaceFirst(
        'export default function TransfersScreen() {\n  return (\n    <div className="flex flex-col gap-6 p-6 bg-[#0B0C14]">\n      <AppHeader />',
        'export default function WiredTransfersScreen({ onNav, onBook }: { onNav?: () => void; onBook?: () => void }) {\n  return (\n    <div className="flex flex-col gap-6 p-6 bg-[#0B0C14]">\n      <AppHeader onNavigate={onNav} onAction={onBook} />',
      )}
''');
      final wiredPage = await _readJsxPage(wiredEntry.path, siteRoot: srcDir.path, id: 'WiredTransfersScreen');
      final wiredOut = Directory('${tmp.path}/wired_pkg');
      writePackage(
        [wiredPage],
        wiredOut.path,
        name: 'reg1_wired_header_pkg',
        options: const Options(layout: PackageLayout.modular, splitStyles: true, splitComponents: true),
      );
      final wiredCode = File('${wiredOut.path}/lib/src/screens/wiredtransfersscreen.dart').readAsStringSync();
      expect('onTap: onAction'.allMatches(wiredCode).length, lessThanOrEqualTo(1));
      await _expectFlutterAnalyzeClean(wiredOut.path);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('Regression #2: cross-screen unification preserves nullable String? params without non-null assertion or assignability errors', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave16_reg2_');
    try {
      final srcDir = Directory('${tmp.path}/src')..createSync(recursive: true);
      Directory('${srcDir.path}/components').createSync(recursive: true);

      File('${srcDir.path}/components/CoachTipItem.tsx').writeAsStringSync('''
export function CoachTipItem({
  alt = false,
  pillTag,
  label,
}: {
  alt?: boolean;
  pillTag?: string;
  label?: string;
}) {
  return (
    <div className="flex items-center justify-between gap-3 rounded-xl bg-[#141624] px-3 py-2 border border-white/10">
      <div className="rounded-full bg-indigo-950 px-2.5 py-1">
        {alt ? (
          <span className="text-xs font-bold text-indigo-300">Expressway</span>
        ) : (
          <div className="flex items-center">
            <span className="text-xs font-bold text-emerald-300">{pillTag}</span>
          </div>
        )}
      </div>
      <div className="flex-1 text-right">
        {alt ? (
          <span className="text-xs text-zinc-300">US-101 HOV lane clear and 4 min faster.</span>
        ) : (
          <span className="text-xs text-zinc-200">{label}</span>
        )}
      </div>
    </div>
  );
}
''');

      final screenAFile = File('${srcDir.path}/BoardScreen.tsx')..writeAsStringSync('''
import { CoachTipItem } from "./components/CoachTipItem";

export default function BoardScreen() {
  return (
    <div className="flex flex-col gap-3 p-4 bg-[#0B0C14]">
      <CoachTipItem alt={true} />
      <CoachTipItem pillTag="Transit" label="Use express lane 2 before merge." />
      <CoachTipItem pillTag="Arrival" label="Terminal 2 curb drop-off is open." />
    </div>
  );
}
''');

      final screenBFile = File('${srcDir.path}/MembersScreen.tsx')..writeAsStringSync('''
import { CoachTipItem } from "./components/CoachTipItem";

export default function MembersScreen() {
  return (
    <div className="flex flex-col gap-3 p-4 bg-[#0B0C14]">
      <CoachTipItem alt={true} />
      <CoachTipItem pillTag="Route" label="Bay Bridge eastbound moving smoothly." />
      <CoachTipItem pillTag="Pickup" label="Passenger waiting near north entrance." />
    </div>
  );
}
''');

      final pageA = await _readJsxPage(screenAFile.path, siteRoot: srcDir.path, id: 'BoardScreen');
      final pageB = await _readJsxPage(screenBFile.path, siteRoot: srcDir.path, id: 'MembersScreen');
      final outDir = Directory('${tmp.path}/pkg');
      writePackage(
        [pageA, pageB],
        outDir.path,
        name: 'reg2_nullable_pkg',
        options: const Options(
          layout: PackageLayout.modular,
          splitStyles: true,
          splitComponents: true,
          foldRepeats: true,
        ),
      );

      final tipFile = File('${outDir.path}/lib/src/components/coach_tip_item.dart');
      expect(tipFile.existsSync(), isTrue);
      final tipCode = tipFile.readAsStringSync();
      // Nullable String? params must stay nullable so callers passing record fields
      // (`String?`) compile cleanly without unnecessary `!` warnings.
      expect(tipCode, contains('String?'));
      await _expectFlutterAnalyzeClean(outDir.path);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('Regression #3: cross-screen _retainUsedWidgets keeps private _Def widgets referenced only inside hoisted _dataDecls tables', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave16_reg3_');
    try {
      final srcDir = Directory('${tmp.path}/src')..createSync(recursive: true);
      Directory('${srcDir.path}/components').createSync(recursive: true);

      File('${srcDir.path}/components/SharedPill.tsx').writeAsStringSync('''
export function SharedPill({ label }: { label: string }) {
  return (
    <div className="flex items-center gap-2 rounded-full bg-[#141624] px-3 py-1.5 border border-white/10">
      <div className="w-2 h-2 rounded-full bg-emerald-400" />
      <span className="text-xs font-semibold text-white">{label}</span>
    </div>
  );
}
''');

      File('${srcDir.path}/components/MetricTile.tsx').writeAsStringSync('''
export function MetricTile({ children }: { children: any }) {
  return (
    <div className="flex flex-col gap-2 rounded-2xl bg-[#141624] p-4 border border-white/10">
      {children}
    </div>
  );
}
''');

      final screenAFile = File('${srcDir.path}/LibraryScreen.tsx')..writeAsStringSync('''
import { SharedPill } from "./components/SharedPill";
import { MetricTile } from "./components/MetricTile";

function MetricTileInner({ label, value, sub, delta }: { label: string; value: string; sub: string; delta: string }) {
  return (
    <div className="flex flex-col gap-1">
      <div className="flex items-center justify-between gap-2">
        <span className="text-xs font-medium text-zinc-400">{label}</span>
        <span className="text-xs font-semibold text-emerald-400">{delta}</span>
      </div>
      <span className="text-2xl font-bold text-white">{value}</span>
      <span className="text-xs text-zinc-500">{sub}</span>
    </div>
  );
}

function SpecialMetricInner() {
  return (
    <div className="flex flex-col gap-2">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <div className="w-2.5 h-2.5 rounded-full bg-indigo-400" />
          <span className="text-xs font-semibold text-indigo-300">Studio Archive</span>
        </div>
        <span className="text-xs font-bold text-amber-300">LIVE</span>
      </div>
      <div className="flex items-baseline justify-between gap-2">
        <span className="text-2xl font-bold text-white">18.4 TB</span>
        <span className="text-xs text-zinc-400">RAID-60 verified</span>
      </div>
      <div className="h-1.5 rounded-full bg-white/10 overflow-hidden">
        <div className="w-3/4 h-full rounded-full bg-indigo-500" />
      </div>
    </div>
  );
}

export default function LibraryScreen() {
  return (
    <div className="flex flex-col gap-4 p-4 bg-[#0B0C14]">
      <SharedPill label="Master Vault" />
      <div className="flex flex-col gap-3">
        <MetricTile>
          <MetricTileInner label="4K HDR Masters" value="142" sub="Dolby Vision" delta="96% bitrate" />
        </MetricTile>
        <MetricTile>
          <SpecialMetricInner />
        </MetricTile>
        <MetricTile>
          <MetricTileInner label="Monthly Runtime" value="42.5h" sub="11 features" delta="+18% vs Oct" />
        </MetricTile>
        <MetricTile>
          <MetricTileInner label="Audio Stems" value="840" sub="Atmos 7.1.4" delta="100% synced" />
        </MetricTile>
      </div>
    </div>
  );
}
''');

      final screenBFile = File('${srcDir.path}/HomeScreen.tsx')..writeAsStringSync('''
import { SharedPill } from "./components/SharedPill";

export default function HomeScreen() {
  return (
    <div className="flex flex-col gap-4 p-4 bg-[#0B0C14]">
      <SharedPill label="Continue Watching" />
      <div className="rounded-2xl bg-[#141624] p-4 border border-white/10">
        <span className="text-sm font-semibold text-white">Featured Premiere</span>
      </div>
    </div>
  );
}
''');

      final pageA = await _readJsxPage(screenAFile.path, siteRoot: srcDir.path, id: 'LibraryScreen');
      final pageB = await _readJsxPage(screenBFile.path, siteRoot: srcDir.path, id: 'HomeScreen');
      final outDir = Directory('${tmp.path}/pkg');
      writePackage(
        [pageA, pageB],
        outDir.path,
        name: 'reg3_datadecl_retain_pkg',
        options: const Options(
          layout: PackageLayout.modular,
          splitStyles: true,
          splitComponents: true,
          foldRepeats: true,
        ),
      );

      final libCode = File('${outDir.path}/lib/src/screens/libraryscreen.dart').readAsStringSync();
      // SpecialMetricInner is extracted as a private widget class referenced inside the
      // hoisted const `_metricTiles` table (`_dataDecls`), so `_retainUsedWidgets` MUST keep it.
      expect(libCode, contains('_SpecialMetricInner('));
      expect(libCode, contains('class _SpecialMetricInner extends'));
      await _expectFlutterAnalyzeClean(outDir.path);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('Regression #4 + render.dart:222: promotes identical callback-only JSX components and exposes the callbacks no caller handles', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave16_reg4_');
    try {
      final srcDir = Directory('${tmp.path}/src')..createSync(recursive: true);
      Directory('${srcDir.path}/components').createSync(recursive: true);

      // Identical across both screens (zero varying props, callback-only onClick):
      // exercises SharedComponents.recordDef exemption at render.dart:222 with factorInteractiveComponents: false.
      File('${srcDir.path}/components/BottomDock.tsx').writeAsStringSync('''
export function BottomDock({ onAction }: { onAction?: () => void }) {
  return (
    <div className="flex items-center justify-between gap-3 rounded-full bg-[#141624] px-4 py-3 border border-white/10">
      <div className="flex items-center gap-2">
        <div className="w-2.5 h-2.5 rounded-full bg-emerald-400" />
        <span className="text-[13px] font-medium text-indigo-100">AI Concierge Ready</span>
      </div>
      <button className="rounded-full bg-indigo-600 px-4 py-1.5 text-[11px] font-bold text-white" onClick={onAction}>
        Launch
      </button>
    </div>
  );
}
''');

      // Screen-local component repeated on ScreenA with an unpassed `onSelect?: () => void`:
      // the tap is not dead, it is the screen's `onSelect`.
      final screenAFile = File('${srcDir.path}/CatalogScreen.tsx')..writeAsStringSync('''
import { BottomDock } from "./components/BottomDock";

function ActionRow({ title, subtitle, onSelect }: { title: string; subtitle: string; onSelect?: () => void }) {
  return (
    <button
      className="flex items-center justify-between gap-3 rounded-xl bg-[#141624] p-4 border border-white/10"
      onClick={onSelect}
    >
      <div className="flex flex-col gap-0.5 text-left">
        <span className="text-sm font-semibold text-white">{title}</span>
        <span className="text-xs text-zinc-400">{subtitle}</span>
      </div>
      <span className="text-xs font-semibold text-indigo-300">Open</span>
    </button>
  );
}

export default function CatalogScreen() {
  return (
    <div className="flex flex-col gap-4 p-4 bg-[#0B0C14]">
      <ActionRow title="Editorial Picks" subtitle="Curated weekly release" />
      <ActionRow title="Studio Essentials" subtitle="Minimalist core wardrobe" />
      <ActionRow title="Archive Capsule" subtitle="Limited seasonal drops" />
      <BottomDock />
    </div>
  );
}
''');

      final screenBFile = File('${srcDir.path}/DetailsScreen.tsx')..writeAsStringSync('''
import { BottomDock } from "./components/BottomDock";

export default function DetailsScreen() {
  return (
    <div className="flex flex-col gap-4 p-4 bg-[#0B0C14]">
      <div className="flex flex-col gap-1 rounded-2xl bg-[#141624] p-5 border border-white/10">
        <span className="text-sm font-semibold text-white">Product Overview</span>
        <span className="text-sm font-semibold text-white">Materials and Care</span>
        <span className="text-sm font-semibold text-white">Shipping Details</span>
      </div>
      <BottomDock />
    </div>
  );
}
''');

      final pageA = await _readJsxPage(screenAFile.path, siteRoot: srcDir.path, id: 'CatalogScreen');
      final pageB = await _readJsxPage(screenBFile.path, siteRoot: srcDir.path, id: 'DetailsScreen');
      final outDir = Directory('${tmp.path}/pkg');
      writePackage(
        [pageA, pageB],
        outDir.path,
        name: 'reg4_cb_prune_promote_pkg',
        options: const Options(
          layout: PackageLayout.modular,
          splitStyles: true,
          splitComponents: true,
          factorInteractiveComponents: false,
        ),
      );

      // 1. Exact callback-only `BottomDock` promoted into public components/ preserving `VoidCallback? onAction`.
      final dockFile = File('${outDir.path}/lib/src/components/bottom_dock.dart');
      expect(dockFile.existsSync(), isTrue);
      final dockCode = dockFile.readAsStringSync();
      expect(dockCode, contains('class BottomDock extends StatelessWidget'));
      expect(dockCode, contains('final VoidCallback? onAction;'));
      expect(dockCode, contains('onTap: () => onAction?.call()'));

      // 2. No caller hands `_ActionRow` a handler: the screen exposes the callback its author declared.
      final catalogCode = File('${outDir.path}/lib/src/screens/catalogscreen.dart').readAsStringSync();
      expect(catalogCode, contains('class _ActionRow extends StatelessWidget'));
      expect('final VoidCallback? onSelect;'.allMatches(catalogCode).length, 2);
      expect(catalogCode, contains('onSelect: onSelect'));
      expect(catalogCode, isNot(contains('onTap: () {}')));

      await _expectFlutterAnalyzeClean(outDir.path);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 120)));
}
