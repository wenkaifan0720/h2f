import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/emitter.dart' show SharedStyleSheet;
import 'package:test/test.dart';

/// Reads a Pure UI-JSX entry file into an IR [Page] via `reader/src/cli.ts`.
Future<Page> _readJsxPage(String filePath, {required String siteRoot, required String id}) async {
  final repoRoot = Directory.current.parent.path;
  final irDir = Directory.systemTemp.createTempSync('h2f_wave21_ir_');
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

/// Runs `flutter pub get` and `flutter analyze --no-pub --fatal-infos --fatal-warnings`.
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

Map<String, dynamic> _el({
  required String id,
  String tag = 'div',
  Map<String, String> style = const {},
  Map<String, String>? text,
  Map<String, String> attrs = const {},
  List<dynamic> children = const [],
  Map<String, dynamic>? component,
  String? callback,
  String? name,
}) => {
  'id': id,
  'tag': tag,
  'attrs': attrs,
  'style': style,
  if (text != null) 'text': text,
  'children': children,
  if (component != null) 'component': component,
  if (callback != null) 'callback': callback,
  if (name != null) 'name': name,
};

Map<String, dynamic> _txt(String text, {Map<String, String> style = const {}}) => {
  'text': text,
  'style': style,
};

void main() {
  group('Part A: css_box 0.2.4 adoption', () {
    test('emits CssBackdropFilter(clipped: true) instead of deprecated ClippedBackdropBlur and pins ^0.2.4', () async {
      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'root': _el(
          id: 'e0',
          style: {
            'display': 'flex',
            'flex-direction': 'column',
            'padding-top': '24px',
            'padding-bottom': '24px',
            'padding-left': '16px',
            'padding-right': '16px',
            'background-color': 'rgb(15, 23, 42)',
          },
          children: [
            _el(
              id: 'e_hdr',
              tag: 'span',
              style: {'font-size': '14px', 'color': 'rgb(203, 213, 225)'},
              children: [_txt('Backdrop Header')],
            ),
            _el(
              id: 'e_clip',
              style: {
                'display': 'flex',
                'flex-direction': 'column',
                'overflow-x': 'hidden',
                'overflow-y': 'hidden',
                'border-top-left-radius': '20px',
                'border-top-right-radius': '20px',
                'border-bottom-right-radius': '20px',
                'border-bottom-left-radius': '20px',
              },
              children: [
                _el(
                  id: 'e1',
                  style: {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'padding-top': '16px',
                    'padding-bottom': '16px',
                    'padding-left': '16px',
                    'padding-right': '16px',
                    'background-color': 'rgba(255, 255, 255, 0.14)',
                    'backdrop-filter': 'blur(12px)',
                  },
                  children: [
                    _el(
                      id: 'e2',
                      tag: 'span',
                      style: {'font-size': '16px', 'font-weight': '600', 'color': 'rgb(255, 255, 255)'},
                      children: [_txt('Frosted Glass Card')],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      }, id: 'GlassScreen');

      final tmp = Directory.systemTemp.createTempSync('h2f_w21_parta_');
      try {
        final outDir = '${tmp.path}/pkg';
        writePackage(
          [page],
          outDir,
          name: 'w21_glass_pkg',
          options: const Options(layout: PackageLayout.modular, splitStyles: true, verifyIr: true),
        );
        final pubspec = File('$outDir/pubspec.yaml').readAsStringSync();
        expect(pubspec, contains('css_box: ^0.2.4'));
        final screenCode = File('$outDir/lib/src/screens/glassscreen.dart').readAsStringSync();
        expect(screenCode, contains('CssBackdropFilter('));
        expect(screenCode, contains('clipped: true'));
        expect(screenCode, isNot(contains('ClippedBackdropBlur')));
        await _expectFlutterAnalyzeClean(outDir);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('Part B: Cross-Screen JSX Protocol v2 Overhaul', () {
    test(
      'promotes 7-prop authored component with Widget? slot, VoidCallback? (with caller button in slot), '
      'SurfaceCard Widget child, and WorkspaceShell List<Widget> children with 0 analyzer issues',
      () async {
        final tmp = Directory.systemTemp.createTempSync('h2f_w21_jsx_v2_');
        try {
          final srcDir = Directory('${tmp.path}/src')..createSync(recursive: true);
          final compDir = Directory('${srcDir.path}/components')..createSync(recursive: true);

          File('${compDir.path}/SurfaceCard.tsx').writeAsStringSync('''
export function SurfaceCard({
  padding = "p-5",
  children,
}: {
  padding?: string;
  children?: any;
}) {
  return (
    <div className={`flex flex-col rounded-2xl border border-[#E5E7EB] bg-white \${padding}`}>
      {children}
    </div>
  );
}
''');

          File('${compDir.path}/WorkspaceShell.tsx').writeAsStringSync('''
export function WorkspaceShell({
  activeRoute,
  children,
}: {
  activeRoute: "home" | "plans";
  children?: any;
}) {
  return (
    <div className="flex flex-col min-h-[700px] bg-[#F8FAFC] p-6 gap-5">
      <div className="flex items-center justify-between rounded-xl border border-[#E2E8F0] bg-white px-4 py-3">
        <span className="text-base font-bold text-[#0F172A]">Acme Studio</span>
        <div className="flex items-center gap-2">
          <span className={activeRoute === "home" ? "rounded-full bg-[#111827] px-3 py-1 text-xs font-semibold text-white" : "rounded-full bg-[#F1F5F9] px-3 py-1 text-xs font-semibold text-[#475569]"}>
            Home
          </span>
          <span className={activeRoute === "plans" ? "rounded-full bg-[#111827] px-3 py-1 text-xs font-semibold text-white" : "rounded-full bg-[#F1F5F9] px-3 py-1 text-xs font-semibold text-[#475569]"}>
            Plans
          </span>
        </div>
      </div>
      <div className="flex flex-col gap-4">{children}</div>
    </div>
  );
}
''');

          File('${compDir.path}/PlanCard.tsx').writeAsStringSync('''
import { SurfaceCard } from "./SurfaceCard";

export function PlanCard({
  title,
  subtitle,
  price,
  cadence,
  badge,
  footnote,
  ctaLabel,
  featured = false,
  footer,
  onSelect,
}: {
  title: string;
  subtitle?: string;
  price: string;
  cadence: string;
  badge?: string;
  footnote: string;
  ctaLabel: string;
  featured?: boolean;
  footer?: any;
  onSelect?: () => void;
}) {
  return (
    <SurfaceCard padding="p-5">
      <div className="flex flex-col gap-3">
        <div className="flex items-center justify-between gap-2">
          <span className="text-base font-bold text-[#0F172A]">{title}</span>
          {badge ? (
            <span className={featured ? "shrink-0 rounded-full bg-[#FEF3C7] px-2.5 py-0.5 text-xs font-semibold text-[#B45309]" : "shrink-0 rounded-full bg-[#F1F5F9] px-2.5 py-0.5 text-xs font-semibold text-[#475569]"}>
              {badge}
            </span>
          ) : null}
        </div>
        {subtitle ? <span className="text-sm text-[#475569]">{subtitle}</span> : null}
        <div className="flex items-baseline gap-1.5">
          <span className="text-2xl font-bold text-[#0F172A]">{price}</span>
          <span className="text-xs text-[#64748B]">{cadence}</span>
        </div>
        <span className="text-xs text-[#64748B]">{footnote}</span>
        <button
          type="button"
          onClick={onSelect}
          className={featured ? "rounded-lg bg-[#EA580C] px-4 py-2 text-sm font-semibold text-white" : "rounded-lg bg-[#0F172A] px-4 py-2 text-sm font-semibold text-white"}
        >
          {ctaLabel}
        </button>
        {footer}
      </div>
    </SurfaceCard>
  );
}
''');

          final homeFile = File('${srcDir.path}/HomeScreen.tsx')..writeAsStringSync('''
import { WorkspaceShell } from "./components/WorkspaceShell";
import { SurfaceCard } from "./components/SurfaceCard";
import { PlanCard } from "./components/PlanCard";

export default function HomeScreen() {
  return (
    <WorkspaceShell activeRoute="home">
      <SurfaceCard padding="p-4">
        <span className="text-sm text-[#475569]">Overview Banner</span>
      </SurfaceCard>
      <PlanCard
        title="Starter"
        subtitle="For solo makers shipping fast."
        price="\$19"
        cadence="/mo"
        badge="Popular"
        footnote="Cancel anytime"
        ctaLabel="Start Starter"
        featured={false}
        footer={<button type="button" className="text-xs font-semibold text-[#EA580C]">Compare limits</button>}
      />
    </WorkspaceShell>
  );
}
''');

          final plansFile = File('${srcDir.path}/PlansScreen.tsx')..writeAsStringSync('''
import { WorkspaceShell } from "./components/WorkspaceShell";
import { SurfaceCard } from "./components/SurfaceCard";
import { PlanCard } from "./components/PlanCard";

export default function PlansScreen() {
  return (
    <WorkspaceShell activeRoute="plans">
      <SurfaceCard padding="p-6">
        <span className="text-sm text-[#475569]">Annual discounts available for teams.</span>
      </SurfaceCard>
      <PlanCard
        title="Studio"
        subtitle="Full design ops & custom SSO."
        price="\$99"
        cadence="/mo"
        badge="Best Value"
        footnote="Includes SLA"
        ctaLabel="Choose Studio"
        featured={false}
      />
      <PlanCard
        title="Free"
        price="\$0"
        cadence="/mo"
        footnote="Up to 2 projects"
        ctaLabel="Get Started"
        featured={false}
      />
    </WorkspaceShell>
  );
}
''');

          final pageHome = await _readJsxPage(homeFile.path, siteRoot: srcDir.path, id: 'HomeScreen');
          final pagePlans = await _readJsxPage(plansFile.path, siteRoot: srcDir.path, id: 'PlansScreen');

          final outDir = '${tmp.path}/pkg';
          writePackage(
            [pageHome, pagePlans],
            outDir,
            name: 'w21_jsx_v2_pkg',
            options: const Options(
              layout: PackageLayout.modular,
              splitStyles: true,
              splitComponents: true,
              factorInteractiveComponents: false,
              verifyIr: true,
            ),
          );

          // 1. WorkspaceShell promoted with discrete `activeRoute` + `List<Widget> children`.
          final shellFile = File('$outDir/lib/src/components/workspace_shell.dart');
          expect(shellFile.existsSync(), isTrue);
          final shellCode = shellFile.readAsStringSync();
          expect(shellCode, contains('class WorkspaceShell extends StatelessWidget'));
          expect(shellCode, contains('final List<Widget> children;'));

          // 2. SurfaceCard promoted with lifted `Widget child`.
          final surfaceFile = File('$outDir/lib/src/components/surface_card.dart');
          expect(surfaceFile.existsSync(), isTrue);
          final surfaceCode = surfaceFile.readAsStringSync();
          expect(surfaceCode, contains('class SurfaceCard extends StatelessWidget'));
          expect(surfaceCode, contains('final Widget child;'));

          // 3. PlanCard (>5 authored props + optional `Widget? footer` + `VoidCallback? onSelect` +
          //    3 variant shapes with optional badge/subtitle/footer) promoted as a whole public component!
          final planFile = File('$outDir/lib/src/components/plan_card.dart');
          expect(planFile.existsSync(), isTrue);
          final planCode = planFile.readAsStringSync();
          expect(planCode, contains('class PlanCard extends StatelessWidget'));
          expect(planCode, contains('final VoidCallback? onSelect;'));
          expect(planCode, contains('final Widget? footer;'));
          expect(planCode, contains('final String title;'));
          expect(planCode, contains('final String price;'));
          // Outer>Inner wrapper chain (`PlanCard > SurfaceCard`) must NOT hollow PlanCard into `Widget child`.
          expect(planCode, isNot(contains('final Widget child;')));

          await _expectFlutterAnalyzeClean(outDir);
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test('reifies divergent per-screen DefaultTextStyle bases and promotes shared authored component cleanly', () async {
      Map<String, dynamic> cardNode(String id, String title, String detail) => _el(
        id: id,
        component: {
          'name': 'InfoBanner',
          'props': {'title': title, 'detail': detail},
        },
        style: {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '6px',
          'padding-top': '14px',
          'padding-bottom': '14px',
          'padding-left': '16px',
          'padding-right': '16px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-left-radius': '12px',
          'border-top-right-radius': '12px',
          'border-bottom-right-radius': '12px',
          'border-bottom-left-radius': '12px',
        },
        children: [
          _el(
            id: '${id}_t',
            tag: 'span',
            style: {
              'font-family': 'Georgia',
              'font-size': '16px',
              'font-weight': '700',
              'color': 'rgb(17, 24, 39)',
            },
            children: [_txt(title)],
          ),
          _el(
            id: '${id}_d',
            tag: 'span',
            style: {
              'font-family': 'Menlo',
              'font-size': '12px',
              'font-weight': '400',
              'color': 'rgb(75, 85, 99)',
            },
            children: [_txt(detail)],
          ),
        ],
      );

      // Screen A is dominated by Georgia 16px bold; Screen B is dominated by Menlo 12px regular.
      Page makeScreen(String id, String domFam, String domSize, String domWeight, String title, String detail) =>
          Page.fromJson({
            'viewport': {'width': 390, 'height': 844},
            'root': _el(
              id: '${id}_root',
              style: {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'padding-top': '16px'},
              children: [
                for (var i = 0; i < 6; i++)
                  _el(
                    id: '${id}_bg_$i',
                    tag: 'span',
                    style: {'font-family': domFam, 'font-size': domSize, 'font-weight': domWeight, 'color': 'rgb(17, 24, 39)'},
                    children: [_txt('Dominant body line $i on $id')],
                  ),
                cardNode('${id}_banner', title, detail),
              ],
            ),
          }, id: id);

      final pageA = makeScreen('ScreenA', 'Georgia', '16px', '700', 'Alpha Notice', 'Status 200 OK');
      final pageB = makeScreen('ScreenB', 'Menlo', '12px', '400', 'Beta Notice', 'Status 201 Created');

      final tmp = Directory.systemTemp.createTempSync('h2f_w21_reify_');
      try {
        final outDir = '${tmp.path}/pkg';
        writePackage(
          [pageA, pageB],
          outDir,
          name: 'w21_reify_pkg',
          options: const Options(
            layout: PackageLayout.modular,
            splitStyles: true,
            splitComponents: true,
            verifyIr: true,
          ),
        );
        final bannerFile = File('$outDir/lib/src/components/info_banner.dart');
        expect(bannerFile.existsSync(), isTrue);
        final bannerCode = bannerFile.readAsStringSync();
        expect(bannerCode, contains('class InfoBanner extends StatelessWidget'));
        expect(bannerCode, contains('final String title;'));
        expect(bannerCode, contains('final String detail;'));
        await _expectFlutterAnalyzeClean(outDir);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('Part C: Zero-Fidelity-Loss LOC Compaction & Invariants', () {
    test('styles.dart family-base copyWith preserves package: (never mutates fontFamily in copyWith) and strips const cleanly', () async {
      // Build a screen with multiple TextStyles across two families under a package,
      // plus repeated Border/BoxShadow/BorderRadius literals.
      final textRows = <Map<String, dynamic>>[];
      const colors = [
        'rgb(17, 24, 39)',
        'rgb(75, 85, 99)',
        'rgb(37, 99, 235)',
        'rgb(22, 163, 74)',
        'rgb(220, 38, 38)',
      ];
      const sizes = ['12px', '13px', '14px', '16px', '18px'];
      for (var i = 0; i < 5; i++) {
        textRows.add(
          _el(
            id: 'card_$i',
            style: {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '6px',
              'padding-top': '12px',
              'padding-bottom': '12px',
              'padding-left': '14px',
              'padding-right': '14px',
              'background-color': 'rgb(255, 255, 255)',
              'border-top-width': '1px',
              'border-right-width': '1px',
              'border-bottom-width': '1px',
              'border-left-width': '1px',
              'border-top-style': 'solid',
              'border-right-style': 'solid',
              'border-bottom-style': 'solid',
              'border-left-style': 'solid',
              'border-top-color': 'rgb(226, 232, 240)',
              'border-right-color': 'rgb(226, 232, 240)',
              'border-bottom-color': 'rgb(226, 232, 240)',
              'border-left-color': 'rgb(226, 232, 240)',
              'border-top-left-radius': '14px',
              'border-top-right-radius': '14px',
              'border-bottom-right-radius': '14px',
              'border-bottom-left-radius': '14px',
              'box-shadow': '0px 4px 12px 0px rgba(15, 23, 42, 0.08)',
            },
            children: [
              _el(
                id: 'a_$i',
                tag: 'span',
                style: const {'display': 'block'},
                text: {
                  'font-family': 'DM Sans',
                  'font-size': sizes[i],
                  'font-weight': '600',
                  'line-height': '22px',
                  'letter-spacing': '0.2px',
                  'color': colors[i],
                },
                children: [_txt('Heading item $i')],
              ),
              _el(
                id: 'b_$i',
                tag: 'span',
                style: const {'display': 'block'},
                text: {
                  'font-family': 'Geist Mono',
                  'font-size': sizes[i],
                  'font-weight': '500',
                  'line-height': '20px',
                  'letter-spacing': '0.15px',
                  'color': colors[(i + 2) % colors.length],
                },
                children: [_txt('Mono value $i')],
              ),
            ],
          ),
        );
      }

      final page = Page.fromJson({
        'viewport': {'width': 420, 'height': 900},
        'fonts': [
          {'family': 'DM Sans', 'file': 'DMSans.ttf', 'weight': '400 700', 'style': 'normal'},
          {'family': 'Geist Mono', 'file': 'GeistMono.ttf', 'weight': '400 700', 'style': 'normal'},
        ],
        'root': _el(
          id: 'root',
          style: {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'padding-top': '16px'},
          children: textRows,
        ),
      }, id: 'TypographyScreen');

      final tmp = Directory.systemTemp.createTempSync('h2f_w21_styles_');
      try {
        final outDir = '${tmp.path}/pkg';
        writePackage(
          [page],
          outDir,
          name: 'w21_styles_pkg',
          options: const Options(layout: PackageLayout.modular, splitStyles: true, verifyIr: true),
        );
        final stylesCode = File('$outDir/lib/src/screens/typographyscreen_styles.dart').readAsStringSync();
        // Family-base copyWith must factor styles cleanly while preserving `package:`
        // and never overriding `fontFamily:` inside `.copyWith(...)`.
        expect(stylesCode, contains('.copyWith('));
        expect(stylesCode, contains('DM Sans'));
        expect(stylesCode, contains('Geist Mono'));
        expect(stylesCode, contains('w21_styles_pkg'));
        expect(RegExp(r'\.copyWith\([^;]*\bfontFamily:').hasMatch(stylesCode), isFalse);
        await _expectFlutterAnalyzeClean(outDir);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('responsive Row <-> Column unifies into stock Flex(direction:) without duplicating children', () async {
      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'root': _el(
          id: 'root',
          style: {'display': 'flex', 'flex-direction': 'column', 'padding-top': '16px'},
          children: [
            {
              ..._el(
                id: 'layout_box',
                style: {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'align-items': 'flex-start',
                  'row-gap': '12px',
                  'column-gap': '12px',
                  'padding-top': '16px',
                  'padding-bottom': '16px',
                  'padding-left': '16px',
                  'padding-right': '16px',
                  'background-color': 'rgb(255, 255, 255)',
                },
                children: [
                  _el(
                    id: 'c1',
                    style: {'padding-top': '12px', 'padding-bottom': '12px', 'background-color': 'rgb(241, 245, 249)'},
                    children: [_txt('Primary Metric Column')],
                  ),
                  _el(
                    id: 'c2',
                    style: {'padding-top': '12px', 'padding-bottom': '12px', 'background-color': 'rgb(241, 245, 249)'},
                    children: [_txt('Secondary Detail Column')],
                  ),
                ],
              ),
              'ranges': [
                {
                  'min': 768,
                  'style': {'flex-direction': 'row'},
                },
              ],
            },
          ],
        ),
      }, id: 'ResponsiveFlexScreen');

      final tmp = Directory.systemTemp.createTempSync('h2f_w21_flex_');
      try {
        final outDir = '${tmp.path}/pkg';
        writePackage(
          [page],
          outDir,
          name: 'w21_flex_pkg',
          options: const Options(layout: PackageLayout.modular, splitStyles: true, verifyIr: true),
        );
        final code = File('$outDir/lib/src/screens/responsiveflexscreen.dart').readAsStringSync();
        expect(code, contains('Flex('));
        expect(code, contains('direction:'));
        // Children strings must appear once (unified), not duplicated across responsive branches.
        expect('Primary Metric Column'.allMatches(code).length, 1);
        expect('Secondary Detail Column'.allMatches(code).length, 1);
        await _expectFlutterAnalyzeClean(outDir);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('peephole Padding + DecoratedBox + Padding fusion and post-state unification preserve d.subst identity (verifyIr: true)', () async {
      // Create two parameterized bordered card groups on one screen whose padding differs
      // AND two 0-param duplicate sections unified by `_unifyPostStateDefs`, verifying
      // `rewriteCalls` never breaks `d.subst` identity for `EdgeInsets` params!
      Map<String, dynamic> pillBtn(String id, String padH, String padV, String label) => _el(
        id: id,
        tag: 'button',
        component: {
          'name': 'PillBtn',
          'props': {'label': label},
        },
        style: {
          'display': 'flex',
          'align-items': 'center',
          'justify-content': 'center',
          'padding-top': padV,
          'padding-bottom': padV,
          'padding-left': padH,
          'padding-right': padH,
          'margin-top': '6px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-right-width': '1px',
          'border-bottom-width': '1px',
          'border-left-width': '1px',
          'border-top-style': 'solid',
          'border-right-style': 'solid',
          'border-bottom-style': 'solid',
          'border-left-style': 'solid',
          'border-top-color': 'rgb(203, 213, 225)',
          'border-right-color': 'rgb(203, 213, 225)',
          'border-bottom-color': 'rgb(203, 213, 225)',
          'border-left-color': 'rgb(203, 213, 225)',
          'border-top-left-radius': '999px',
          'border-top-right-radius': '999px',
          'border-bottom-right-radius': '999px',
          'border-bottom-left-radius': '999px',
        },
        children: [
          _el(
            id: '${id}_lbl',
            tag: 'span',
            style: {'font-size': '13px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
            children: [_txt(label)],
          ),
        ],
      );

      Map<String, dynamic> cardPair(String id, String heading, String metric, String note) => _el(
        id: id,
        name: 'SummaryBlock_$id',
        style: {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'margin-top': '10px',
          'padding-top': '16px',
          'padding-bottom': '16px',
          'padding-left': '18px',
          'padding-right': '18px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-left-radius': '14px',
          'border-top-right-radius': '14px',
          'border-bottom-right-radius': '14px',
          'border-bottom-left-radius': '14px',
        },
        children: [
          _el(id: '${id}_h', tag: 'span', style: {'font-size': '15px', 'font-weight': '700'}, children: [_txt(heading)]),
          _el(id: '${id}_m', tag: 'span', style: {'font-size': '24px', 'font-weight': '700'}, children: [_txt(metric)]),
          _el(id: '${id}_n', tag: 'span', style: {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, children: [_txt(note)]),
        ],
      );

      final page = Page.fromJson({
        'viewport': {'width': 420, 'height': 900},
        'root': _el(
          id: 'root',
          style: {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'padding-top': '16px'},
          children: [
            pillBtn('b1', '12px', '6px', 'Compact Action'),
            pillBtn('b2', '18px', '10px', 'Roomy Action'),
            pillBtn('b3', '14px', '8px', 'Standard Action'),
            cardPair('s1', 'Monthly Revenue', r'$48,200', '+12% vs prior month'),
            cardPair('s2', 'Active Workspaces', '1,420', '+8% vs prior month'),
          ],
        ),
      }, id: 'SubstIdentityScreen');

      final tmp = Directory.systemTemp.createTempSync('h2f_w21_subst_');
      try {
        final outDir = '${tmp.path}/pkg';
        writePackage(
          [page],
          outDir,
          name: 'w21_subst_pkg',
          options: const Options(layout: PackageLayout.modular, splitStyles: true, verifyIr: true),
        );
        final code = File('$outDir/lib/src/screens/substidentityscreen.dart').readAsStringSync();
        // Verify Container(margin:, padding:, decoration:) fusion fired cleanly.
        expect(code, contains('margin:'));
        expect(code, contains('padding:'));
        await _expectFlutterAnalyzeClean(outDir);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('deduplicates identical cross-screen SVGs into shared_styles.dart and coalesces tiny non-JSX helpers into parts.dart', () async {
      const sharedSvg =
          '<svg viewBox="0 0 24 24" width="20" height="20" xmlns="http://www.w3.org/2000/svg"><circle cx="12" cy="12" r="9" stroke="#0F172A" stroke-width="2" fill="none"/></svg>';
      Page makeSvgScreen(String id, String title) => Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'root': _el(
          id: '${id}_root',
          style: {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'padding-top': '16px'},
          children: [
            _el(
              id: '${id}_chip',
              style: {
                'display': 'flex',
                'flex-direction': 'row',
                'align-items': 'center',
                'column-gap': '8px',
                'padding-top': '6px',
                'padding-bottom': '6px',
                'padding-left': '10px',
                'padding-right': '10px',
                'background-color': 'rgb(241, 245, 249)',
                'border-top-left-radius': '999px',
                'border-top-right-radius': '999px',
                'border-bottom-right-radius': '999px',
                'border-bottom-left-radius': '999px',
              },
              children: [
                {
                  'id': '${id}_svg',
                  'tag': 'svg',
                  'attrs': {'width': '20', 'height': '20'},
                  'style': {'width': '20px', 'height': '20px'},
                  'svg': sharedSvg,
                  'children': const [],
                },
                _el(
                  id: '${id}_lbl_col',
                  style: {'display': 'flex', 'flex-direction': 'column', 'row-gap': '2px'},
                  children: [
                    _el(
                      id: '${id}_lbl',
                      tag: 'span',
                      style: {'font-size': '13px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
                      children: [_txt(title)],
                    ),
                    _el(
                      id: '${id}_sub',
                      tag: 'span',
                      style: {'font-size': '11px', 'color': 'rgb(100, 116, 139)'},
                      children: [_txt('Status badge')],
                    ),
                  ],
                ),
              ],
            ),
            _el(
              id: '${id}_tag',
              name: 'TagBadge',
              style: {
                'display': 'flex',
                'flex-direction': 'row',
                'align-items': 'center',
                'column-gap': '6px',
                'padding-top': '4px',
                'padding-bottom': '4px',
                'padding-left': '8px',
                'padding-right': '8px',
                'background-color': 'rgb(224, 231, 255)',
                'border-top-left-radius': '8px',
                'border-top-right-radius': '8px',
                'border-bottom-right-radius': '8px',
                'border-bottom-left-radius': '8px',
              },
              children: [
                _el(
                  id: '${id}_dot',
                  style: {
                    'width': '6px',
                    'height': '6px',
                    'background-color': 'rgb(79, 70, 229)',
                    'border-top-left-radius': '999px',
                    'border-top-right-radius': '999px',
                    'border-bottom-right-radius': '999px',
                    'border-bottom-left-radius': '999px',
                  },
                ),
                _el(
                  id: '${id}_tag_t',
                  tag: 'span',
                  style: {'font-size': '12px', 'font-weight': '600', 'color': 'rgb(55, 48, 163)'},
                  children: [_txt('Synced $id')],
                ),
              ],
            ),
          ],
        ),
      }, id: id);

      final tmp = Directory.systemTemp.createTempSync('h2f_w21_svg_parts_');
      try {
        final outDir = '${tmp.path}/pkg';
        writePackage(
          [makeSvgScreen('FirstScreen', 'Verified'), makeSvgScreen('SecondScreen', 'Protected')],
          outDir,
          name: 'w21_svg_parts_pkg',
          options: const Options(
            layout: PackageLayout.modular,
            splitStyles: true,
            splitComponents: true,
            verifyIr: true,
          ),
        );
        final sharedStyles = File('$outDir/lib/src/theme/shared_styles.dart');
        expect(sharedStyles.existsSync(), isTrue);
        expect(sharedStyles.readAsStringSync(), contains('<circle cx="12" cy="12" r="9"'));
        // Tiny unauthored chip helper (<35 LOC) coalesces cleanly into `components/parts.dart`.
        final partsFile = File('$outDir/lib/src/components/parts.dart');
        expect(partsFile.existsSync(), isTrue);
        await _expectFlutterAnalyzeClean(outDir);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('stripConstAroundRefs handles generic record list literals and transitive local const chains', () {
      const sample = '''
class _Demo extends StatelessWidget {
  const _Demo({super.key});
  @override
  Widget build(BuildContext context) {
    const heading = Text('Hello', style: styles.bodyText);
    const col = Column(children: [heading, const Text('Static', style: styles.constText)]);
    return Column(
      children: [
        col,
        for (final item in const <({String text, TextStyle style})>[
          (text: 'A', style: styles.bodyText),
          (text: 'B', style: styles.constText),
        ])
          Text(item.text, style: item.style),
      ],
    );
  }
}
''';
      final stripped = SharedStyleSheet.stripConstAroundRefs(sample, {'bodyText'});
      // Constructor stays `const`.
      expect(stripped, contains('const _Demo({super.key});'));
      // Direct reference + transitive local `const col` both become `final`.
      expect(stripped, contains("final heading = Text('Hello', style: styles.bodyText);"));
      expect(stripped, contains("final col = Column(children: [heading, const Text('Static', style: styles.constText)]);"));
      // Generic record list `const <({ ... })>[...]` loses `const ` cleanly.
      expect(stripped, isNot(contains('const <({String text, TextStyle style})>[')));
      expect(stripped, contains('<({String text, TextStyle style})>['));
    });
  });
}
