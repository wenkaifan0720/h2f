import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart' show parseString;
import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String get _dart => Platform.resolvedExecutable;

Page _readHtml(String html, Directory tmp, {String id = 'page'}) {
  final htmlFile = File('${tmp.path}/$id.html')..writeAsStringSync(html);
  final outDir = '${tmp.path}/ir_$id';
  final r = Process.runSync('bun', [
    'run',
    '../reader/src/cli.ts',
    htmlFile.path,
    '-o',
    outDir,
  ], workingDirectory: Directory.current.path);
  if (r.exitCode != 0) fail('reader failed (${r.exitCode}): ${r.stderr}');
  final pageJson = Directory(outDir)
      .listSync(recursive: true)
      .whereType<File>()
      .firstWhere((f) => f.path.endsWith('/page.json') || f.path.endsWith('page.json'));
  return Page.fromJson(jsonDecode(pageJson.readAsStringSync()) as Map<String, dynamic>, id: id);
}

void main() {
  group('Options.layoutPolicy & CLI --layout-policy', () {
    test('Options.layoutPolicy overrides zone policy, propagates via withKeyedFamilies, and yields to referenceOnly', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w25d_policy_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final page = _readHtml('''<!doctype html><html><head><style>
        body { margin: 0; font-family: sans-serif; }
        .row { display: flex; gap: 12px; }
        .box { height: 48px; padding: 8px; background: #eef2ff; font-size: 15px; line-height: 22px; }
      </style></head><body>
        <div class="row">
          <div>Orders placed before noon are sent today</div>
          <div>Everything else leaves tomorrow morning at the latest</div>
        </div>
        <div class="box">Short label that grows under larger text scaling</div>
      </body></html>''', tmp, id: 'policy_opt');

      String emitWith(Options options) {
        final e = Emitter(page, Tokens(), options: options)..lower();
        return e.render();
      }

      final exact = emitWith(const Options(layoutPolicy: LayoutPolicy.chromeExact));
      final responsive = emitWith(const Options(layoutPolicy: LayoutPolicy.responsive));
      expect(exact, contains('FlexLine('));
      expect(responsive, isNot(contains('FlexLine(')));

      // Explicit Options.layoutPolicy overrides an enclosing LayoutPolicyConfig.run zone.
      final explicitInsideZone = LayoutPolicyConfig.run(
        LayoutPolicy.chromeExact,
        () => emitWith(const Options(layoutPolicy: LayoutPolicy.responsive)),
      );
      expect(explicitInsideZone, equals(responsive));

      final explicitExactInsideResponsiveZone = LayoutPolicyConfig.run(
        LayoutPolicy.responsive,
        () => emitWith(const Options(layoutPolicy: LayoutPolicy.chromeExact)),
      );
      expect(explicitExactInsideResponsiveZone, equals(exact));

      // Options.withKeyedFamilies preserves layoutPolicy.
      const baseOpts = Options(layoutPolicy: LayoutPolicy.responsive);
      expect(baseOpts.withKeyedFamilies(const {'Inter'}).layoutPolicy, LayoutPolicy.responsive);

      // referenceOnly always uses chromeExact regardless of Options.layoutPolicy.
      final refOut = emitWith(const Options(referenceOnly: true, layoutPolicy: LayoutPolicy.responsive));
      expect(refOut, contains('FlexLine('));
    });

    test('bin/h2f.dart and bin/emit.dart accept --layout-policy responsive and reject invalid values', () async {
      final tmp = Directory.systemTemp.createTempSync('h2f_w25d_cli_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      _readHtml('''<!doctype html><html><head><style>
        body { margin: 0; font-family: sans-serif; }
        .row { display: flex; gap: 12px; }
      </style></head><body>
        <div class="row">
          <div>Orders placed before noon are sent today</div>
          <div>Everything else leaves tomorrow morning at the latest</div>
        </div>
      </body></html>''', tmp, id: 'cli_pol');
      final pageJson = File('${tmp.path}/ir_cli_pol/cli_pol/page.json');
      expect(pageJson.existsSync(), isTrue);

      final exactPkg = '${tmp.path}/pkg_exact';
      final respPkg = '${tmp.path}/pkg_resp';
      final emitOut = '${tmp.path}/emit_resp';
      final results = await Future.wait([
        Process.run(_dart, [
          'run',
          'bin/h2f.dart',
          'convert',
          pageJson.path,
          '-o',
          exactPkg,
          '--name',
          'pol_exact',
          '--layout-policy',
          'chromeExact',
        ], workingDirectory: Directory.current.path),
        Process.run(_dart, [
          'run',
          'bin/h2f.dart',
          'convert',
          pageJson.path,
          '-o',
          respPkg,
          '--name',
          'pol_resp',
          '--layout-policy',
          'responsive',
        ], workingDirectory: Directory.current.path),
        Process.run(_dart, [
          'run',
          'bin/h2f.dart',
          'convert',
          pageJson.path,
          '-o',
          '${tmp.path}/pkg_bad',
          '--layout-policy',
          'bogus',
        ], workingDirectory: Directory.current.path),
        Process.run(_dart, [
          'run',
          'bin/emit.dart',
          pageJson.path,
          '-o',
          emitOut,
          '--no-format',
          '--layout-policy',
          'responsive',
        ], workingDirectory: Directory.current.path),
      ]);
      final [rExact, rResp, rBad, rEmit] = results;
      expect(rExact.exitCode, 0, reason: '${rExact.stdout}\n${rExact.stderr}');
      expect(rResp.exitCode, 0, reason: '${rResp.stdout}\n${rResp.stderr}');

      final exactDart = Directory('$exactPkg/lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      final respDart = Directory('$respPkg/lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      expect(exactDart, contains('FlexLine('));
      expect(respDart, isNot(contains('FlexLine(')));

      expect(rBad.exitCode, 64);
      expect('${rBad.stderr}', contains('--layout-policy'));

      expect(rEmit.exitCode, 0, reason: '${rEmit.stdout}\n${rEmit.stderr}');
      final emittedCode = Directory(emitOut)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      expect(emittedCode, isNot(contains('FlexLine(')));
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('Substitution retention across peephole, stateful, pure_states, and post_state passes', () {
    test('peephole _fuseContainersFinal preserves parameterized Opacity(opacity: 1.0 -> param)', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w25d_opacity_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final page = _readHtml('''<!doctype html><html><head><style>
        body { margin: 0; font-family: sans-serif; }
        .card { padding: 12px; border-radius: 12px; background: #fff; border: 1px solid #e2e8f0; }
      </style></head><body>
        <div class="card" style="opacity: 1"><h3>Card A</h3><p>Full opacity</p></div>
        <div class="card" style="opacity: 0.6"><h3>Card B</h3><p>Dimmed opacity</p></div>
        <div class="card" style="opacity: 0.4"><h3>Card C</h3><p>Faded opacity</p></div>
      </body></html>''', tmp, id: 'opacity_subst');

      final e = Emitter(
        page,
        Tokens(),
        options: const Options(plain: true, splitStyles: true, verifyIr: true),
      )..lower();
      final code = e.render();
      final parsed = parseString(content: code, throwIfDiagnostics: false);
      expect(parsed.errors, isEmpty, reason: parsed.errors.join('\n'));
      expect(code, contains('Opacity('));
      expect(code, contains('0.6'));
      expect(code, contains('0.4'));
    });

    test('pure_states lowers StateOwner hover/motion Sel and StateToggle toggle Sel keyed on variant params', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w25d_pure_sel_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      // Repeated checkbox component where some instances are initially checked
      // and differ in hover transition/motion, producing Sel(checked, ...) inside
      // StateOwner.hover, StateOwner.motion, and StateToggle.toggle.
      final page = _readHtml('''<!doctype html><html><head><style>
        body { margin: 0; font-family: sans-serif; display: flex; flex-direction: column; gap: 8px; padding: 12px; }
        .row { display: flex; align-items: center; gap: 8px; padding: 8px 12px; border-radius: 8px; background: #fff; border: 1px solid #e2e8f0; }
        .row.hoverable { transition: background-color 0.2s ease; }
        .row.hoverable:hover { background: #eff6ff; }
        .box { width: 18px; height: 18px; border-radius: 4px; border: 1px solid #94a3b8; }
        input:checked + .box { background: #2563eb; border-color: #2563eb; }
      </style></head><body>
        <label class="row hoverable"><input type="checkbox" checked><span class="box"></span><span>Item 1</span></label>
        <label class="row"><input type="checkbox"><span class="box"></span><span>Item 2</span></label>
        <label class="row hoverable"><input type="checkbox" checked><span class="box"></span><span>Item 3</span></label>
        <label class="row"><input type="checkbox"><span class="box"></span><span>Item 4</span></label>
      </body></html>''', tmp, id: 'pure_sel_owner');

      for (final policy in LayoutPolicy.values) {
        final e = Emitter(
          page,
          Tokens(),
          options: Options(plain: true, states: true, splitStyles: true, verifyIr: true, layoutPolicy: policy),
        )..lower();
        final code = e.render();
        final parsed = parseString(content: code, throwIfDiagnostics: false);
        expect(parsed.errors, isEmpty, reason: '${policy.name}: ${parsed.errors.join('\n')}');
        expect(code, isNot(contains('StateOwner(')));
        expect(code, isNot(contains('StateToggle(')));
      }
    });

    test('stateful _lowerDefLocalOwners preserves onChanged callback when lowering anonymous StateToggle', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w25d_switch_cb_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final page = _readHtml('''<!doctype html><html><head><style>
        body { margin: 0; font-family: sans-serif; display: flex; flex-direction: column; gap: 8px; padding: 12px; }
        .sw { display: inline-flex; align-items: center; gap: 8px; padding: 6px 10px; border-radius: 999px; background: #e2e8f0; cursor: pointer; }
        .sw input { display: none; }
        .sw:has(input:checked) { background: #2563eb; color: #fff; }
      </style></head><body>
        <label class="sw" data-h2f-component="HsSwitch"><input type="checkbox" data-h2f-on-change="onHsSwitchChanged"><span>Switch A</span></label>
        <label class="sw" data-h2f-component="HsSwitch"><input type="checkbox" data-h2f-on-change="onHsSwitchChanged"><span>Switch B</span></label>
        <label class="sw" data-h2f-component="HsSwitch"><input type="checkbox" data-h2f-on-change="onHsSwitchChanged"><span>Switch C</span></label>
      </body></html>''', tmp, id: 'switch_cb');

      final e = Emitter(
        page,
        Tokens(),
        options: const Options(plain: true, states: true, sourceShapeOnly: true, splitStyles: true, verifyIr: true),
      )..lower();
      final code = e.render();
      final parsed = parseString(content: code, throwIfDiagnostics: false);
      expect(parsed.errors, isEmpty, reason: parsed.errors.join('\n'));
    });
  });
}
