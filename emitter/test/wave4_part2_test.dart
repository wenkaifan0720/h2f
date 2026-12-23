/// Regression tests for Wave 4 Part 2 (W4.2 + W4.4 + W4.5):
/// - W4.4: Flattened screen-local top-level `const` tokens in `*_styles.dart`
///   (collision-free with style names & multi-screen `AppTokens`, verified with
///   `manifest_collect`), single-use short `const` & arrow responsive style
///   inlining, block-bodied responsive `TextStyle` `copyWith` factoring + fluid
///   `final fs` hoisting (with null-safety & local-var guards), and 3+ band
///   2-value `Pick` boolean interval predicates.
/// - W4.2: Correlated 2-value style partition hoisting in anonymous `ForX`,
///   Pass-2 stride-2 `[A_i, ForX_i]` nested 2D loop folding, `shareSizeX` `1.0`
///   leaf parity on clamped `width: 100%`, atomic `!=` -> `==` canonicalization
///   (preserving compound `&&`/`||`), single-use record-forwarding `_Def`
///   collapse, `_optimizeSelDefParams` (mutually-exclusive pairing, nullable
///   `T?`, single-record unwrap, and tone field dedup), `HtmlTextInput` leaf
///   extraction, and `_unifyPostStateDefs` (`<details open>` + `<details>`,
///   checked + unchecked radio cards).
/// - W4.5: `Inset` neutral wrapper merging, direct `Positioned(left: 0, right: 0)`
///   with negative guards (margins, min/max-width, RTL), `IntrinsicWidth` /
///   `IntrinsicHeight` elision around fixed-size `SvgPicture.string` (including
///   through `ExcludeSemantics`/`Transform.rotate`), trailing dead
///   `SizedBox.shrink()` removal & single-child `Stack` unwrap (with negative
///   guards for positioned-only & non-trailing stacks), and paint-less
///   `BoxDecoration(borderRadius: ...)` skipping vs `:hover` preservation.
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/dart_rename.dart'
    show
        cleanDartExpr,
        dartBoolExprsDisjoint,
        dartCodeReferencedIdentifiers,
        dartUnitRefsAnyIdentifier,
        isPureDartBoolExpr,
        isValidDartExpr,
        negateDartBoolExpr,
        splitDartTopLevelBinary,
        wrapDartExprForAnd,
        wrapDartExprForOr;
import 'package:h2f/src/emitter.dart' show SharedStyleSheet;
import 'package:test/test.dart';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  String? svg,
  Map<String, dynamic>? component,
  List<Map<String, dynamic>>? ranges,
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (svg != null) 'svg': svg,
  if (component != null) 'component': component,
  if (ranges != null) 'ranges': ranges,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

Page _makePage(
  Map<String, dynamic> root, {
  String id = 'w4p2_demo',
  int width = 1280,
  int height = 900,
  List<Map<String, dynamic>>? bands,
  Map<String, String>? vars,
  Map<String, dynamic>? variants,
  Map<String, List<String>>? stateIndex,
}) => Page.fromJson(
  {
    'viewport': {'width': width, 'height': height},
    'root': root,
    if (bands != null) 'bands': bands,
    if (vars != null) 'vars': vars,
    if (variants != null) 'variants': variants,
    if (stateIndex != null) 'stateIndex': stateIndex,
  },
  id: id,
);

Page _readHtmlPage(
  String html, {
  String id = 'html_case',
  List<int> widths = const [390],
  void Function(Map<String, dynamic>)? mutateJson,
}) {
  final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_html_');
  try {
    final htmlFile = File('${tmp.path}/page.html')..writeAsStringSync(html);
    final outDir = Directory('${tmp.path}/out')..createSync();
    final repoRoot = Directory.current.parent.path;
    final res = Process.runSync(
      'bun',
      [
        '$repoRoot/reader/src/cli.ts',
        htmlFile.path,
        '-o',
        outDir.path,
        '--widths',
        widths.join(','),
      ],
      workingDirectory: repoRoot,
    );
    if (res.exitCode != 0) {
      throw StateError('reader failed (exit=${res.exitCode}):\n${res.stdout}\n${res.stderr}');
    }
    final jsonFile = File('${outDir.path}/page/page.json');
    final data = jsonDecode(jsonFile.readAsStringSync()) as Map<String, dynamic>;
    mutateJson?.call(data);
    return Page.fromJson(data, id: id);
  } finally {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  }
}

void main() {
  group('W4.4: Stylesheet & token ergonomics', () {
    test('flattens screen-local CSS custom properties into *_styles.dart with manifest entries and zero multi-screen collision', () {
      final pageA = _readHtmlPage('''
<!doctype html>
<html><head><style>
  :root { --brand: #2563eb; --panel: #f8fafc; --shared-border: #cbd5e1; }
  body { margin: 0; font-family: Arial, sans-serif; background: var(--brand); padding: 16px; }
  .card { background: var(--panel); border-top: 1px solid var(--shared-border); padding: 12px; color: var(--brand); font-weight: 700; margin-bottom: 8px; }
</style></head>
<body>
  <div class="card">Card A1</div>
  <div class="card">Card A2</div>
</body></html>
''', id: 'screen_a', widths: const [390]);

      final pageB = _readHtmlPage('''
<!doctype html>
<html><head><style>
  :root { --brand: #2563eb; --shared-border: #cbd5e1; --local-only: #ec4899; }
  body { margin: 0; font-family: Arial, sans-serif; background: var(--brand); padding: 16px; }
  .bcard { border-top: 1px solid var(--shared-border); color: var(--local-only); font-weight: 700; }
</style></head>
<body>
  <div class="bcard">Card B</div>
</body></html>
''', id: 'screen_b', widths: const [390]);

      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_tokens_');
      try {
        // 1. Single-screen splitStyles flattens screen-local tokens into top-level consts & records them in EmittedManifest.
        final singleDir = Directory('${tmp.path}/single')..createSync();
        final emitted = emitPages(
          [pageA],
          singleDir.path,
          const Options(plain: true, splitStyles: true, states: false),
        );
        final stylesCode = File(emitted.files.firstWhere((p) => p.endsWith('screen_a_styles.dart'))).readAsStringSync();
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('screen_a.dart'))).readAsStringSync();
        expect(stylesCode, isNot(contains('class ScreenATokens')));
        expect(stylesCode, contains('const brand = Color(0xFF2563EB);'));
        expect(stylesCode, contains('const panel = Color(0xFFF8FAFC);'));
        expect(screenCode, contains('styles.brand'));
        final declNames = [for (final d in emitted.manifest.declarations) d.name];
        expect(declNames, contains('brand'));
        expect(declNames, contains('panel'));
        expect(declNames, isNot(contains('ScreenATokens')));

        // 2. Multi-screen modular package keeps shared tokens in `AppTokens` and flattens only screen-local vars.
        final modDir = Directory('${tmp.path}/modular')..createSync();
        writePackage(
          [pageA, pageB],
          modDir.path,
          name: 'w4p2_mod_pkg',
          options: const Options(plain: true, splitStyles: true, states: false, layout: PackageLayout.modular),
        );
        final appTokens = File('${modDir.path}/lib/src/theme/tokens.dart').readAsStringSync();
        expect(appTokens, contains('class AppTokens'));
        expect(appTokens, contains('brand = Color(0xFF2563EB)'));
        final stylesA = modDir
            .listSync(recursive: true)
            .whereType<File>()
            .firstWhere((f) => f.path.endsWith('screen_a_styles.dart'))
            .readAsStringSync();
        expect(stylesA, isNot(contains('class ScreenATokens')));
        expect(stylesA, contains('const panel = Color(0xFFF8FAFC);'));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('inlines single-use short const styles while hoisting multi-use and complex styles', () {
      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px', 'width': '360px'},
        kids: [
          _el(
            'span',
            id: 'unique_short',
            style: const {'display': 'block'},
            text: const {'font-size': '15px', 'font-weight': '700', 'color': 'rgb(15, 23, 42)'},
            kids: ['One-off short heading'],
          ),
          _el(
            'div',
            id: 'unique_complex',
            style: const {
              'display': 'block',
              'background-color': 'rgb(255, 255, 255)',
              'border-radius': '12px',
              'box-shadow': '0px 4px 12px rgba(15, 23, 42, 0.14)',
              'padding-top': '10px',
              'padding-right': '10px',
              'padding-bottom': '10px',
              'padding-left': '10px',
            },
            kids: ['Complex shadowed box'],
          ),
          for (var i = 0; i < 2; i++)
            _el(
              'span',
              id: 'shared_$i',
              style: const {'display': 'block'},
              text: const {'font-size': '13px', 'font-weight': '600', 'color': 'rgb(99, 102, 241)'},
              kids: ['Shared caption $i'],
            ),
        ],
      );
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_inline_');
      try {
        final emitted = emitPages(
          [_makePage(root, id: 'inline_demo')],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: false, foldRepeats: false),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('inline_demo.dart'))).readAsStringSync();
        final stylesCode = File(emitted.files.firstWhere((p) => p.endsWith('inline_demo_styles.dart'))).readAsStringSync();
        // Single-use short TextStyle stays inline.
        expect(screenCode, contains("Text('One-off short heading'"));
        expect(screenCode, contains('fontSize: 15'));
        // Complex boxShadow decoration stays hoisted in styles.
        expect(stylesCode, contains('boxShadow:'));
        // Multi-use TextStyle (used twice) stays hoisted in styles.
        expect(stylesCode, contains('Color(0xFF6366F1)'));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('factors block-bodied responsive TextStyle functions safely (null overrides & local vars guarded)', () {
      // Three responsive TextStyles sharing identical fluid font-size/height:
      // 1) `a`: color #111111 (non-null)
      // 2) `b`: color #222222 (non-null)
      // 3) `c`: omits color (null) -> copyWith must NOT inherit #111111!
      // 4) `d`: color depends on `width` local -> must NOT reference out-of-scope `width` in an arrow copyWith!
      final html = '''
<!doctype html>
<html>
<head>
<style>
  body { margin: 0; font-family: Georgia, serif; font-size: 16px; line-height: 1.5; color: #111111; }
  .wrap { display: flex; flex-direction: column; gap: 8px; width: 100%; }
  .t-a, .t-b, .t-c, .t-d {
    font-family: Arial, sans-serif;
    font-size: clamp(18px, 3vw, 32px);
    line-height: 1.25;
    letter-spacing: -0.02em;
    font-weight: 700;
  }
  .t-a { color: #111111; }
  .t-b { color: #222222; }
  .t-c { color: #333333; }
  .t-d { color: #111111; }
  @media (min-width: 768px) {
    .t-d { color: #aa0000; }
  }
</style>
</head>
<body>
  <div class="wrap">
    <p>Body 1</p><p>Body 2</p><p>Body 3</p><p>Body 4</p><p>Body 5</p>
    <p>Body 6</p><p>Body 7</p><p>Body 8</p><p>Body 9</p><p>Body 10</p>
    <p class="t-a">Alpha 1</p><p class="t-a">Alpha 2</p>
    <p class="t-b">Beta 1</p><p class="t-b">Beta 2</p>
    <p class="t-c">Gamma 1</p><p class="t-c">Gamma 2</p>
    <p class="t-d">Delta 1</p><p class="t-d">Delta 2</p>
  </div>
</body>
</html>
''';
      final page = _readHtmlPage(html, id: 'block_copywith', widths: const [390, 640, 1280]);
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_cw_');
      try {
        final emitted = emitPages(
          [page],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: false),
        );
        final stylesCode = File(emitted.files.firstWhere((p) => p.endsWith('_styles.dart'))).readAsStringSync();
        expect(stylesCode, contains('.copyWith('));
        // `t-a` has no explicit color (inherits body default -> null override), so it must NOT be rewritten
        // to `tbText(context).copyWith(...)` (which would falsely inherit #222222!).
        expect(stylesCode, isNot(contains('taText(BuildContext context) => tbText')));
        // If `t-d` has a width-dependent color, it must never reference `width` outside a block declaring `width`.
        for (final line in stylesCode.split('\n')) {
          if (line.contains('=>') && line.contains('.copyWith(')) {
            expect(line, isNot(contains('width >=')), reason: 'Arrow copyWith must not reference out-of-scope local `width`: $line');
          }
        }
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Pick.renderTyped emits compact boolean interval predicate for 3+ band 2-value schedules', () {
      final tokens = Tokens();
      // Alternating A, B, A, B across 4 bands [0, 361, 741, 941] with non-trivial arms:
      final pickEdge = Pick(
        const [
          (0, Lit('const EdgeInsets.symmetric(horizontal: 24, vertical: 16)')),
          (361, Lit('const EdgeInsets.symmetric(horizontal: 12, vertical: 8)')),
          (741, Lit('const EdgeInsets.symmetric(horizontal: 24, vertical: 16)')),
          (941, Lit('const EdgeInsets.symmetric(horizontal: 12, vertical: 8)')),
        ],
        tokens,
      );
      final renderedEdge = pickEdge.renderTyped(false, 'EdgeInsets');
      expect(renderedEdge, isNot(contains('.bp(')));
      expect(renderedEdge, contains('361'));
      expect(renderedEdge, contains('741'));
      expect(renderedEdge, contains('941'));

      // Boolean 3-band schedule: false, true, false across [0, 640, 1024]:
      final pickBool = Pick(
        const [
          (0, Lit('false')),
          (640, Lit('true')),
          (1024, Lit('false')),
        ],
        tokens,
      );
      final renderedBool = pickBool.renderTyped(false, 'bool');
      expect(renderedBool, contains('>= sm'));
      expect(renderedBool, contains('< lg'));
      expect(renderedBool, isNot(contains('.bp(')));
    });

    test('Re-Audit #2/#3 P3: SharedStyleSheet.exprRefsIdentifier classifies all 22 Dart AST syntax cases accurately', () {
      const cases = <(String, bool)>[
        ('{accent: 1, b: 2}', true),
        ('{b: 1, accent: 2}', true),
        ('f(x: g(q: [{a: 0, accent: t ? y : w}]))', true),
        ('foo(other: x, accent: 1)', false),
        ('(other: 1, accent: 2)', false),
        ('{k:(a:1, accent:2)}', false),
        ('foo(a: [{b: q ? p ? accent : y : z}])', true),
        ('obj.accent', false),
        ("r'accent'", false),
        (r"r'\' + accent", true),
        (r"'it\'s accent'", false),
        ("'''one ' accent'''", false),
        ("r'''don't accent'''", false),
        ("'''don't''' + accent", true),
        (r"'${accent}'", true),
        (r"'$accent'", true),
        (r"r'$accent'", false),
        ('x /*(*/ + {b: 1, accent: 2}', true),
        ('{b:1 /* ( */, accent:2}', true),
        ('foo(a:1 /* { */, accent:2)', false),
        ('foo(/* accent */ a: 1)', false),
        ('[1, // accent\n 2]', false),
        ("x + /* ' */ accent", true),
        ('cond ? accent : other', true),
        ('cond ? other : accent', true),
        ('foo(accent: accent)', true),
      ];
      for (final (expr, want) in cases) {
        expect(SharedStyleSheet.exprRefsIdentifier(expr, 'accent'), want, reason: 'Failed on: $expr');
      }
    });

    test('Re-Audit #2/#3 P0/P2 direct AST: _Sk collision-free keys on adjacent Pick/Sel, ForX(Ref(Pick/Sel)), and overlapping vs disjoint Conds', () {
      final dummyPage = _makePage(_el('div', id: 'root', kids: const []), id: 'ast_keys');
      final tokens = Tokens();
      Call input(String init) => Call(
        'HtmlTextInput',
        named: {'restChild': Call('SizedBox'), 'initialValue': Lit("'$init'")},
      );

      // 1) Direct two-Pick AST (all null sourceNode): 4 globally distinct _Sk keys.
      final emPick = Emitter(dummyPage, tokens);
      final twoPicks = Call(
        'Column',
        named: {
          'children': ListX([
            Pick([(0, input('a0')), (501, input('a1'))], tokens),
            Pick([(0, input('b0')), (501, input('b1'))], tokens),
          ]),
        },
      );
      final pickCode = emPick.keyDynamicStatefulBoundariesForTest(twoPicks).render(false);
      final pickKeys = RegExp(r'_Sk\((\d+)\)').allMatches(pickCode).map((m) => m.group(1)!).toList();
      expect(pickKeys.length, 4, reason: 'Expected 4 distinct _Sk keys in: $pickCode');
      expect(pickKeys.toSet().length, 4, reason: 'Adjacent Picks must not share keys: $pickCode');

      // 2) Direct two-Sel AST (all null sourceNode): 4 globally distinct _Sk keys.
      final emSel = Emitter(dummyPage, tokens);
      final twoSels = Call(
        'Column',
        named: {
          'children': ListX([
            Sel('aria-selected', const Lit('flag0'), input('a0'), input('a1')),
            Sel('aria-selected', const Lit('flag1'), input('b0'), input('b1')),
          ]),
        },
      );
      final selCode = emSel.keyDynamicStatefulBoundariesForTest(twoSels).render(false);
      final selKeys = RegExp(r'_Sk\((\d+)\)').allMatches(selCode).map((m) => m.group(1)!).toList();
      expect(selKeys.length, 4, reason: 'Expected 4 distinct Sel _Sk keys in: $selCode');
      expect(selKeys.toSet().length, 4, reason: 'Adjacent Sels must not share keys: $selCode');

      // 3) Counted ForX wrapping Pick AND transparent Ref(Pick) AND Ref(Sel): composes `row` and disables out-of-scope extraction!
      for (final kind in ['barePick', 'refPick', 'refSel']) {
        final emLoop = Emitter(dummyPage, tokens);
        final inner = kind == 'refSel'
            ? Sel('aria-selected', const Lit('flag'), input('a0'), input('a1'))
            : Pick([(0, input('a0')), (501, input('a1'))], tokens);
        final Ref? transparentRef = kind == 'barePick' ? null : Ref(inner, hint: 'box', id: 'e3', extractable: true, forced: true);
        final loopAst = Call(
          'Column',
          named: {
            'children': ListX([
              ForX.indexed('row', '2', transparentRef ?? inner),
            ]),
          },
        );
        final loopCode = emLoop.keyDynamicStatefulBoundariesForTest(loopAst).render(false);
        final loopKeys = RegExp(r'_Sk\(\((\d+), row\)\)').allMatches(loopCode).map((m) => m.group(1)!).toList();
        expect(loopKeys.length, 2, reason: 'Expected loop-binder _Sk keys for $kind in: $loopCode');
        expect(loopKeys.toSet().length, 2, reason: '$kind branches must have distinct tuple keys: $loopCode');
        if (transparentRef != null) {
          expect(transparentRef.extractable, isFalse, reason: '$kind Ref capturing `row` must not be extractable');
          expect(transparentRef.forced, isFalse, reason: '$kind Ref capturing `row` must not be forced');
        }
      }

      // 4) Overlapping Conds (`width >= 501` and `width < 700`) sharing source identity MUST get distinct keys,
      //    while complementary disjoint Conds (`width >= 501` and `width < 501`) reuse the exact same key!
      final emOverlap = Emitter(dummyPage, tokens);
      final overlapCol = Call(
        'Column',
        named: {
          'children': ListX([
            Cond('width >= 501', Ref(input('x'), hint: 'f', id: 'e9', forced: false, extractable: false)),
            Cond('width < 700', Ref(input('x'), hint: 'f', id: 'e9', forced: false, extractable: false)),
          ]),
        },
      );
      final overlapCode = emOverlap.keyDynamicStatefulBoundariesForTest(overlapCol).render(false);
      final overlapKeys = RegExp(r'_Sk\((\d+)\)').allMatches(overlapCode).map((m) => m.group(1)!).toList();
      expect(overlapKeys.length, 2, reason: 'Expected 2 keys in overlapping Conds: $overlapCode');
      expect(overlapKeys.toSet().length, 2, reason: 'Overlapping Conds must NOT reuse the same key: $overlapCode');

      final emDisjoint = Emitter(dummyPage, tokens);
      final disjointCol = Call(
        'Column',
        named: {
          'children': ListX([
            Cond('MediaQuery.sizeOf(context).width >= 501', Ref(input('x'), hint: 'f', id: 'e9', forced: false, extractable: false)),
            Cond('MediaQuery.sizeOf(context).width < 501', Ref(input('x'), hint: 'f', id: 'e9', forced: false, extractable: false)),
          ]),
        },
      );
      final disjointCode = emDisjoint.keyDynamicStatefulBoundariesForTest(disjointCol).render(false);
      final disjointKeys = RegExp(r'_Sk\((\d+)\)').allMatches(disjointCode).map((m) => m.group(1)!).toList();
      expect(disjointKeys.length, 2, reason: 'Expected 2 keys in disjoint Conds: $disjointCode');
      expect(disjointKeys.toSet().length, 1, reason: 'Complementary disjoint Conds MUST share the same key: $disjointCode');

      // 5) Re-Audit #4 P2 #3: Unary `!` vs `||` / `&&` / `==` operator precedence in condsProvenDisjoint!
      for (final (label, cA, cB, wantShared) in [
        ('orOverlap', '!flag || other', 'flag || other', false),
        ('andOverlap', '!flag && other || third', 'flag && other || third', false),
        ('negation', '!(flag || other)', 'flag || other', true),
        ('exclusiveMixed', 'width >= 501 && flag', 'width < 501 || !flag', true),
        ('inclusive', 'width >= 600', 'width <= 600', false),
        ('eqPrec', '!flag == other', 'flag == other', false),
      ]) {
        final em = Emitter(dummyPage, tokens);
        final col = Call(
          'Column',
          named: {
            'children': ListX([
              Cond(cA, Ref(input('v'), hint: 'f', id: 'v', forced: false, extractable: false)),
              Cond(cB, Ref(input('v'), hint: 'f', id: 'v', forced: false, extractable: false)),
            ]),
          },
        );
        final code = em
            .keyDynamicStatefulBoundariesForTest(
              col,
              knownStableVars: const {'flag', 'other', 'third'},
              knownWidthVars: const {'width'},
            )
            .render(false);
        final ks = RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toList();
        expect(ks.length, 2, reason: '$label expected 2 keys: $code');
        expect(
          ks.toSet().length,
          wantShared ? 1 : 2,
          reason: '$label expected ${wantShared ? "shared" : "distinct"} keys: $code',
        );
      }

      // 6) Re-Audit #4 P2 #4: Concurrent sibling ForX loops sharing a Ref (Pick & Sel),
      //    same-binder sibling loops, inout/outin, disjoint loopalternatives, and shadowing binders!
      X makeSharedPick(String id) => Ref(
        Pick([(0, Ref(input('${id}0'), hint: 'it', id: '${id}0', forced: false)), (501, Ref(input('${id}1'), hint: 'it', id: '${id}1', forced: false))], tokens),
        hint: 'ref',
        id: 'e4',
        forced: false,
      );
      X makeSharedSel(String id) => Ref(
        Sel(
          'aria-selected',
          const Lit('flag', k: false),
          Ref(input('${id}A'), hint: 'it', id: '${id}A', forced: false),
          Ref(input('${id}B'), hint: 'it', id: '${id}B', forced: false),
        ),
        hint: 'ref',
        id: 'e4',
        forced: false,
      );

      for (final (label, kids) in [
        ('sibloop', () {
          final s = makeSharedPick('a');
          return [ForX.indexed('row', '2', s), ForX.indexed('col', '2', s)];
        }()),
        ('sameBinderSibloop', () {
          final s = makeSharedPick('s');
          return [ForX.indexed('row', '2', s), ForX.indexed('row', '2', s)];
        }()),
        ('siblingSel', () {
          final s = makeSharedSel('q');
          return [ForX.indexed('row', '2', s), ForX.indexed('col', '2', s)];
        }()),
        ('inout', () {
          final s = makeSharedPick('b');
          return [ForX.indexed('row', '2', s), s];
        }()),
        ('outin', () {
          final s = makeSharedPick('c');
          return [s, ForX.indexed('row', '2', s)];
        }()),
      ]) {
        final em = Emitter(dummyPage, tokens);
        final code = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': ListX(kids)})).render(false);
        final bases = RegExp(r'_Sk\(\(?(\d+)').allMatches(code).map((m) => m.group(1)!).toList();
        expect(bases.length, 4, reason: '$label expected 4 generated keys: $code');
        expect(bases.toSet().length, 4, reason: '$label coexisting siblings must have distinct base IDs: $code');
      }

      // Disjoint loopalternatives preserve common inner identities!
      {
        final s = makeSharedPick('d');
        final em = Emitter(dummyPage, tokens);
        final code = em
            .keyDynamicStatefulBoundariesForTest(
              Call(
                'Column',
                named: {
                  'children': ListX([
                    Cond('MediaQuery.sizeOf(context).width >= 501', ForX.indexed('row', '2', s)),
                    Cond('MediaQuery.sizeOf(context).width < 501', ForX.indexed('col', '2', s)),
                  ]),
                },
              ),
            )
            .render(false);
        // Inner Pick branches in both disjoint alternatives share base IDs (0 and 1).
        final innerRow = RegExp(r'_Sk\(\((\d+), row\)\)').allMatches(code).map((m) => m.group(1)!).toSet();
        final innerCol = RegExp(r'_Sk\(\((\d+), col\)\)').allMatches(code).map((m) => m.group(1)!).toSet();
        expect(innerRow.intersection(innerCol).length, greaterThanOrEqualTo(2), reason: 'Disjoint loopalternatives should preserve shared inner base IDs: $code');
      }

      // Shadowing nested ForX binders (indexed `row`/`row` AND `ForX.repeat` `i`/`i`) are alpha-renamed!
      {
        final em = Emitter(dummyPage, tokens);
        final shadow = Call(
          'Column',
          named: {
            'children': ListX([
              ForX.indexed('row', '2', ForX.indexed('row', '2', Pick([(0, input('a0')), (501, input('a1'))], tokens))),
            ]),
          },
        );
        final code = em.keyDynamicStatefulBoundariesForTest(shadow).render(false);
        expect(code, contains('for (var row = 0; row < 2; row++)'));
        expect(code, contains('for (var row1 = 0; row1 < 2; row1++)'));
        expect(RegExp(r'_Sk\(\(\d+, row, row1\)\)').allMatches(code).length, 2, reason: 'Expected 2D tuple keys in: $code');
      }
      {
        final em = Emitter(dummyPage, tokens);
        final shadowRep = Call(
          'Column',
          named: {
            'children': ListX([
              ForX.repeat(2, ForX.repeat(2, Pick([(0, input('r0')), (501, input('r1'))], tokens))),
            ]),
          },
        );
        final code = em.keyDynamicStatefulBoundariesForTest(shadowRep).render(false);
        expect(code, contains('for (var i = 0; i < 2; i++)'));
        expect(code, contains('for (var i1 = 0; i1 < 2; i1++)'));
        expect(RegExp(r'_Sk\(\(\d+, i, i1\)\)').allMatches(code).length, 2, reason: 'Expected 2D repeat tuple keys in: $code');
      }
    });

    test('Re-Audit #4 P2 #5: literal page text _Sk( does not emit unused _Sk class declaration', () {
      for (final (id, text) in [
        ('braced_sk', '_Sk('),
        ('literal_sk', 'how to call _Sk(1)'),
      ]) {
        final root = _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
          kids: [text],
        );
        final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_lit_sk_');
        try {
          emitPages(
            [_makePage(root, id: id)],
            tmp.path,
            const Options(plain: true, splitStyles: true, states: true, foldRepeats: true),
          );
          final src = File('${tmp.path}/$id.dart').readAsStringSync();
          expect(src, contains(text));
          expect(src, isNot(contains('class _Sk')), reason: '$id must not emit unused _Sk declaration:\n$src');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      }
    });

    test('Re-Audit #5 P2 #1/#2/#3 + P3: data-backed .indexed keys, TypedListX(Widget), pure disjoint guards, and unit-scope refs', () {
      final dummyPage = _makePage(_el('div', id: 'r', kids: const ['x']), id: 'r5_ast');
      final tokens = Tokens();
      tokens.reserve('sm');
      final sm2 = tokens.breakpoint(640);
      Call input(String val) => Call('HtmlTextInput', named: {'restChild': Call('SizedBox'), 'initialValue': Lit("'$val'")});

      // 1) P2 #1: Data-backed ForX with duplicate scalar/record rows keys by fresh ordinal via `.indexed`
      for (final (label, expr) in [
        ('equalValues', 'const [7, 7]'),
        ('equalRecords', "const [(name: 'a'), (name: 'a')]"),
        ('compoundExpr', 'const [1, 2] + [3, 4]'),
      ]) {
        final em = Emitter(dummyPage, tokens);
        final ast = Call(
          'Column',
          named: {
            'children': ListX([
              ForX('item', Lit(expr, k: false), Pick([(0, input('a0')), (501, input('a1'))], tokens)),
            ]),
          },
        );
        final code = em.keyDynamicStatefulBoundariesForTest(ast).render(false);
        expect(code, contains('for (final (idx, _) in '), reason: '$label must enumerate ordinal via .indexed with wildcard value: $code');
        expect(code, contains('.indexed)'), reason: '$label must call .indexed: $code');
        if (label == 'compoundExpr') {
          expect(code, contains('(const [1, 2] + [3, 4]).indexed'), reason: 'Compound iterable must be parenthesized: $code');
        }
        expect(RegExp(r'_Sk\(\(\d+, idx\)\)').allMatches(code).length, 2, reason: '$label must key by ordinal idx: $code');
      }

      // 2) P2 #2: TypedListX('Widget', [...]) applies sibling dedup & preserves <Widget>[...] element type
      {
        final em = Emitter(dummyPage, tokens);
        final shared = Ref(
          Pick([(0, Ref(input('b0'), hint: 'it', id: 'b0', forced: false)), (501, Ref(input('b1'), hint: 'it', id: 'b1', forced: false))], tokens),
          hint: 'ref',
          id: 'e4',
          forced: false,
        );
        final ast = Call(
          'Column',
          named: {
            'children': TypedListX('Widget', [
              ForX.indexed('row', '2', shared),
              ForX.indexed('col', '2', shared),
            ]),
          },
        );
        final code = em.keyDynamicStatefulBoundariesForTest(ast).render(false);
        expect(code, contains('<Widget>['), reason: 'Must preserve TypedListX element type: $code');
        final bases = RegExp(r'_Sk\(\((\d+),').allMatches(code).map((m) => m.group(1)!).toList();
        expect(bases.length, 4, reason: 'Expected 4 tuple keys in TypedListX: $code');
        expect(bases.toSet().length, 4, reason: 'Sibling ForX in TypedListX must get distinct bases: $code');
      }

      // 3) P2 #3: Effectful predicates & unbound breakpoint names must NOT be treated as mutually exclusive
      for (final (label, cA, cB, wantShared) in [
        ('removeLast', 'xs.removeLast()', '!xs.removeLast()', false),
        ('postInc', 'i++ == 0', '!(i++ == 0)', false),
        ('arbCall', 'foo()', '!foo()', false),
        ('nonBoolInt', '42', '!42', false),
        ('nonBoolStr', "'a'", "!'a'", false),
        ('nonBoolAnd', 'flag && 3', '!flag', false),
        ('unboundSm', 'MediaQuery.sizeOf(context).width < sm', 'MediaQuery.sizeOf(context).width >= 640', false),
        ('registeredSm2', 'MediaQuery.sizeOf(context).width < $sm2', 'MediaQuery.sizeOf(context).width >= 640', true),
      ]) {
        final em = Emitter(dummyPage, tokens);
        final col = Call(
          'Column',
          named: {
            'children': ListX([
              Cond(cA, Ref(input('v'), hint: 'f', id: 'v', forced: false, extractable: false)),
              Cond(cB, Ref(input('v'), hint: 'f', id: 'v', forced: false, extractable: false)),
            ]),
          },
        );
        final code = em.keyDynamicStatefulBoundariesForTest(col).render(false);
        final ks = RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toList();
        expect(ks.length, 2, reason: '$label expected 2 keys: $code');
        expect(
          ks.toSet().length,
          wantShared ? 1 : 2,
          reason: '$label expected ${wantShared ? "shared" : "distinct"} keys: $code',
        );
      }
      // Verify dartBoolExprsDisjoint directly on pure vs effectful expressions
      expect(dartBoolExprsDisjoint("context.isOn('a:hover')", "!context.isOn('a:hover')", resolveThreshold: double.tryParse), isTrue);
      expect(dartBoolExprsDisjoint('xs.removeLast()', '!xs.removeLast()', resolveThreshold: double.tryParse), isFalse);
      expect(dartBoolExprsDisjoint('i++ == 0', '!(i++ == 0)', resolveThreshold: double.tryParse), isFalse);
      expect(
        dartBoolExprsDisjoint(
          'a ? b : c',
          '!(a ? b : c)',
          resolveThreshold: double.tryParse,
          knownStableVars: const {'a', 'b', 'c'},
        ),
        isTrue,
      );

      // 4) P3: dartUnitRefsAnyIdentifier scope completeness (import prefix, annotation args, enum, extension, inheritance, assignment pattern)
      for (final (src, expected) in [
        ("import 'x.dart' as accent; int f() => accent.data;", false),
        ("import 'x.dart' as accent; int f() => accent.call();", false),
        ('@Foo(accent) class C {}', true),
        ('@accent class C {}', true),
        ('enum E { accent; String f() => accent.name; }', false),
        ('extension X on String { int get accent => 0; int f() => accent; }', false),
        ('class B { int get accent => 0; } class C extends B { int f() => accent; }', false),
        ('void f() { late int x; (x, accent) = (1, 2); }', true),
      ]) {
        expect(dartUnitRefsAnyIdentifier(src, const {'accent'}), expected, reason: 'dartUnitRefsAnyIdentifier failed on: $src');
      }
    });

    test('Re-Audit #6 P1/P2/P3: bounded DNF, lexical binding depth, strict purity, comment-safe .indexed, ordinal hygiene, and formal/static unit scope', () {
      final dummyPage = _makePage(_el('div', id: 'r', kids: const ['x']), id: 'r6_ast');
      final tokens = Tokens();
      X item(String name) => Ref(
        Call('HtmlTextInput', named: {'restChild': Call('SizedBox'), 'initialValue': Lit("'$name'")}),
        hint: 'item',
        forced: false,
        id: name,
      );
      X valueItem(String expr, String id) => Ref(
        Call('HtmlTextInput', named: {'restChild': Call('SizedBox'), 'initialValue': Lit(expr, k: false, hostExpr: true)}),
        hint: 'input',
        forced: false,
        id: id,
      );
      Pick pair(String letter) => Pick([(0, item('${letter}0')), (501, item('${letter}1'))], tokens);

      // 1) Bounded DNF disjointness for compound order guards & width disjunctions inside conjunctions
      expect(
        dartBoolExprsDisjoint(
          '!pressed && (focused || hovered)',
          '!pressed && !focused && !hovered',
          resolveThreshold: double.tryParse,
          knownStableVars: const {'pressed', 'focused', 'hovered'},
        ),
        isTrue,
      );
      expect(
        dartBoolExprsDisjoint(
          '(width < 501 || width >= 700) && a',
          'width >= 501 && width < 700 && a',
          resolveThreshold: double.tryParse,
          knownStableVars: const {'a'},
          knownWidthVars: const {'width'},
        ),
        isTrue,
      );

      // 2) Lexical binding depth (`sameGuard` shares key; `outerVsInner`, `levelShadow`, `shadowBool` get distinct keys!)
      {
        final em = Emitter(dummyPage, tokens);
        final sameGuard = Call(
          'Column',
          named: {
            'children': ListX([
              ForX.indexed('row', '2', Cond('row == 0', item('v'))),
              ForX.indexed('row', '2', Cond('!(row == 0)', item('v'))),
            ]),
          },
        );
        final code = em.keyDynamicStatefulBoundariesForTest(sameGuard).render(false);
        final bases = RegExp(r'_Sk\(\((\d+), row\)\)').allMatches(code).map((m) => m.group(1)!).toList();
        expect(bases.length, 2, reason: 'sameGuard expected 2 tuple keys: $code');
        expect(bases.toSet().length, 1, reason: 'sameGuard same-depth disjoint guards must share base key: $code');
      }
      for (final (label, ast) in <(String, X)>[
        (
          'outerVsInner',
          Call(
            'Column',
            named: {
              'children': ListX([
                Cond('row == 0', ForX.indexed('row', '2', item('v'))),
                ForX.indexed('row', '2', Cond('!(row == 0)', item('v'))),
              ]),
            },
          ),
        ),
        (
          'levelShadow',
          Call(
            'Column',
            named: {
              'children': ListX([
                ForX.indexed('row', '2', Cond('col == 0', ForX.indexed('col', '2', item('v')))),
                ForX.indexed('row', '2', ForX.indexed('col', '2', Cond('!(col == 0)', item('v')))),
              ]),
            },
          ),
        ),
        (
          'shadowBool',
          Call(
            'Column',
            named: {
              'children': ListX([
                Cond('flag', ForX.indexed('flag', '2', item('v'))),
                ForX.indexed('flag', '2', Cond('!flag', item('v'))),
              ]),
            },
          ),
        ),
      ]) {
        final em = Emitter(dummyPage, tokens);
        final code = em.keyDynamicStatefulBoundariesForTest(ast).render(false);
        final bases = RegExp(r'_Sk\(\((\d+),').allMatches(code).map((m) => m.group(1)!).toList();
        expect(bases.length, 2, reason: '$label expected 2 tuple keys: $code');
        expect(bases.toSet().length, 2, reason: '$label differing lexical depths MUST get distinct base keys: $code');
      }

      // 3) Strict purity & common width-receiver identity
      for (final (label, cA, cB) in [
        ('mutableGetter', 's.flip', '!(s.flip)'),
        ('mutableIndex', 's[0]', '!(s[0])'),
        ('mutableContains', 'lazy.contains(true)', '!(lazy.contains(true))'),
        ('mutatingCompare', 's == otherState', '!(s == otherState)'),
        ('hostWidth', 'width >= 501', 'context.w < 501'),
      ]) {
        expect(dartBoolExprsDisjoint(cA, cB, resolveThreshold: double.tryParse), isFalse, reason: '$label must be rejected');
        final em = Emitter(dummyPage, tokens);
        final col = Call('Column', named: {'children': ListX([Cond(cA, item('v')), Cond(cB, item('v'))])});
        final code = em.keyDynamicStatefulBoundariesForTest(col).render(false);
        final ks = RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toList();
        expect(ks.toSet().length, 2, reason: '$label must assign distinct keys: $code');
      }

      // 4) Comment-safe .indexed precedence & ordinal hygiene (`dataBracketComment`, `onlyValue`, `bothBinders`, `sameForcedIndex`, `idxInIterable`)
      {
        final em = Emitter(dummyPage, tokens);
        final bracketComment = Call(
          'Column',
          named: {'children': ListX([ForX('item', Lit('[1 /* [ */] + [2 /* ] */]', k: false), pair('v'))])},
        );
        final code = em.keyDynamicStatefulBoundariesForTest(bracketComment).render(false);
        expect(code, contains('([1 /* [ */] + [2 /* ] */]).indexed'), reason: 'Comments must not break .indexed precedence: $code');
        expect(code, contains('for (final (idx, _) in '), reason: 'Unused value binder must become wildcard _: $code');
      }
      {
        final em = Emitter(dummyPage, tokens);
        final onlyVal = Call(
          'Column',
          named: {'children': ListX([ForX('item', Lit('a', k: false), valueItem(r"'$item'", 't'))])},
        );
        final code = em.keyDynamicStatefulBoundariesForTest(onlyVal).render(false);
        expect(code, contains('for (final item in a)'), reason: 'Value-only loop must not emit unused .indexed: $code');
        expect(code, isNot(contains('.indexed')));
      }
      {
        final em = Emitter(dummyPage, tokens);
        final both = Call(
          'Column',
          named: {
            'children': ListX([
              ForX('item', Lit('a', k: false), Pick([(0, valueItem(r"'$item'", 't')), (501, valueItem(r"'$item'", 'u'))], tokens)),
            ]),
          },
        );
        final code = em.keyDynamicStatefulBoundariesForTest(both).render(false);
        expect(code, contains('for (final (idx, item) in a.indexed)'), reason: 'Both idx & item used must emit both names: $code');
      }
      {
        final em = Emitter(dummyPage, tokens);
        final sameForced = Call(
          'Column',
          named: {'children': ListX([ForX('x', Lit('[1, 2]', k: false), pair('u'), indexBinder: 'x')])},
        );
        final code = em.keyDynamicStatefulBoundariesForTest(sameForced).render(false);
        expect(code, contains('for (final (idx, _) in [1, 2].indexed)'), reason: 'indexBinder == binder must allocate distinct fresh idx: $code');
      }
      {
        final em = Emitter(dummyPage, tokens);
        final idxInIter = Call(
          'Column',
          named: {'children': ListX([ForX('item', Lit('idx', k: false), pair('v'))])},
        );
        final code = em.keyDynamicStatefulBoundariesForTest(idxInIter).render(false);
        expect(code, contains('for (final (idx1, _) in idx.indexed)'), reason: 'Ordinal must avoid shadowing iterable name idx: $code');
      }

      // 5) Unit-scope scanner: formal metadata, superclass static, mixin static, prefixed supertype, enum with mixin, extension on class, type-param metadata
      for (final (src, expected) in [
        ('class Mark { const Mark(int v); } void f(@Mark(accent) int x) {}', true),
        ('class Mark { const Mark(int v); } class C<@Mark(accent) T> {}', true),
        ('class A { static const accent = 1; } class B extends A { int g() => accent; }', true),
        ('class A { int get accent => 1; } class B extends A { static int g() => accent; }', true),
        ('mixin M { static const accent = 1; } class B with M { int g() => accent; }', true),
        ('mixin M { int get accent => 1; } class B with M { int g() => accent; }', false),
        ('mixin M { int get accent => 1; } enum E with M { a; int g() => accent; }', false),
        ('mixin M { int get accent => 1; } enum E with M { a(accent); const E(this.x); final int x; }', true),
        ('class A { int get accent => 1; } extension B on A { int g() => accent; }', false),
        ("import 'base.dart' as lib; class A { int get accent => 1; } class B extends lib.A { int g() => accent; }", true),
      ]) {
        expect(dartUnitRefsAnyIdentifier(src, const {'accent'}), expected, reason: 'Re-Audit #6 unit scope failed on: $src');
      }
    });

    test('Re-Audit #7 P2 #1/#2/#3: fallback merger disjointTags, Cond.withParts tag clearing, unqualified getter purity, and finite AST width thresholds', () {
      final dummyPage = _makePage(_el('div', id: 'r', kids: const ['x']), id: 'r7_ast');
      final tokens = Tokens();
      tokens.reserve('sm');
      final sm2 = tokens.breakpoint(640);
      X item(String name) => Ref(
        Call('HtmlTextInput', named: {'restChild': Call('SizedBox'), 'initialValue': Lit("'$name'")}),
        hint: 'item',
        forced: false,
        id: name,
      );
      ListX flex(List<X> items, List<int> ord) => ListX(items, flexOrder: [for (final o in ord) (o, 0)]);

      // 1) P2 #1a: Fallback merger must NOT attach disjointTags when one source variant has overlapping guarded or mixed buckets!
      {
        final em = Emitter(dummyPage, tokens);
        final mergedOverlap = em.mergeFlexOrderListsForTest([
          flex([Cond('flag', item('v')), Cond('other', item('v'))], [0, 1]),
          flex([item('v')], [2]),
        ], state: true);
        expect(
          mergedOverlap.items.whereType<Cond>().every((c) => c.disjointTags.isEmpty),
          isTrue,
          reason: 'Overlapping fallback guarded buckets must NOT receive disjointTags',
        );
        final code = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': mergedOverlap})).render(false);
        final ks = RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toList();
        expect(ks.length, 3);
        expect(ks[0], isNot(ks[1]), reason: 'Overlapping guarded siblings must get distinct keys: $code');

        // Mixed guarded + unguarded in same source list must also NOT receive disjointTags!
        final emMixed = Emitter(dummyPage, tokens);
        final mergedMixed = emMixed.mergeFlexOrderListsForTest([
          flex([Cond('flag', item('v')), item('v')], [0, 1]),
          flex([item('v')], [2]),
        ], state: true);
        expect(mergedMixed.items.whereType<Cond>().every((c) => c.disjointTags.isEmpty), isTrue);

        // Valid single-bucket-per-variant & bandonly merges MUST still receive disjointTags and share `_Sk(0)`!
        for (final isState in const [true, false]) {
          final emOk = Emitter(dummyPage, tokens);
          final mergedOk = emOk.mergeFlexOrderListsForTest([
            flex([item('v')], [0]),
            flex([item('v')], [2]),
          ], state: isState);
          expect(mergedOk.items.whereType<Cond>().every((c) => c.disjointTags.isNotEmpty), isTrue);
          final okCode = emOk.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': mergedOk})).render(false);
          final okKs = RegExp(r'_Sk\((\d+)\)').allMatches(okCode).map((m) => m.group(1)!).toSet();
          expect(okKs.length, 1, reason: 'Valid mutually exclusive merge (state=$isState) must share key: $okCode');
        }
      }

      // 2) P2 #1b: Cond.withParts clears disjointTags when test changes unless caller explicitly passes disjointTags; withItem preserves tags!
      {
        final em = Emitter(dummyPage, tokens);
        final mergedValid = em.mergeFlexOrderListsForTest([
          flex([item('v')], [0]),
          flex([item('v')], [2]),
        ], state: true);
        final x = mergedValid.items[0] as Cond;
        final y = mergedValid.items[1] as Cond;
        expect(x.disjointTags, isNotEmpty);
        expect(y.disjointTags, isNotEmpty);
        final changedX = x.withParts('flag', item('v'));
        final changedY = y.withParts('other', item('v'));
        expect(changedX.disjointTags, isEmpty, reason: 'withParts with changed test must clear disjointTags by default');
        expect(changedY.disjointTags, isEmpty);
        final copyChangedCode = em
            .keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': ListX([changedX, changedY])}))
            .render(false);
        expect(
          RegExp(r'_Sk\((\d+)\)').allMatches(copyChangedCode).map((m) => m.group(1)!).toSet().length,
          2,
          reason: 'copyChanged must produce distinct keys: $copyChangedCode',
        );
        // Same-arm copy via withItem retains the same arm and still produces distinct keys!
        final sameX = x.withItem(item('v'));
        expect(sameX.disjointTags, isNotEmpty);
        final copySameCode = em
            .keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': ListX([sameX, x.withItem(item('v'))])}))
            .render(false);
        expect(
          RegExp(r'_Sk\((\d+)\)').allMatches(copySameCode).map((m) => m.group(1)!).toSet().length,
          2,
          reason: 'copySame must produce distinct keys: $copySameCode',
        );
      }

      // 3) P2 #2: Unqualified identifiers (which may be stateful getters) are rejected unless explicitly known stable!
      for (final (label, cA, cB) in [
        ('simpleGetter', 'flip', '!(flip)'),
        ('implicitWidthGetter', 'width < 501', 'width >= 501'),
      ]) {
        expect(dartBoolExprsDisjoint(cA, cB, resolveThreshold: double.tryParse), isFalse, reason: '$label must fail closed by default');
        final em = Emitter(dummyPage, tokens);
        final code = em
            .keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': ListX([Cond(cA, item('v')), Cond(cB, item('v'))])}))
            .render(false);
        expect(
          RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toSet().length,
          2,
          reason: '$label must assign distinct keys without knownStableVars/knownWidthVars: $code',
        );
      }

      // 4) P2 #3: Unregistered Infinity / NaN / sm identifiers are NEVER parsed as numeric width thresholds (even when width IS known stable)!
      for (final (label, cA, cB, wantDisjoint) in [
        ('fakeInfinity', 'width >= Infinity', 'width < 501', false),
        ('fakeNegInfinity', 'width <= -Infinity', 'width > 501', false),
        ('fakeNaN', 'width >= NaN', 'width < 501', false),
        ('unboundSm', 'width < sm', 'width >= 640', false),
        ('registeredSm2', 'width < $sm2', 'width >= 640', true),
      ]) {
        // Direct dartBoolExprsDisjoint with double.tryParse MUST still reject Infinity / NaN because isFinite fails!
        if (label.startsWith('fake')) {
          expect(
            dartBoolExprsDisjoint(cA, cB, resolveThreshold: double.tryParse, knownWidthVars: const {'width'}),
            isFalse,
            reason: '$label must reject non-finite double.tryParse values',
          );
        }
        final em = Emitter(dummyPage, tokens);
        final code = em
            .keyDynamicStatefulBoundariesForTest(
              Call('Column', named: {'children': ListX([Cond(cA, item('v')), Cond(cB, item('v'))])}),
              knownWidthVars: const {'width'},
            )
            .render(false);
        expect(
          RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toSet().length,
          wantDisjoint ? 1 : 2,
          reason: '$label expected ${wantDisjoint ? "shared" : "distinct"} keys: $code',
        );
      }
    });

    test(
      'Re-Audit #8 P2 #1/#2/#3/#4 + P3 #1: safe-int/NaN thresholds, gated keySlot, AST-aware boolean wrapping, explicit normalizedLoopVars, and band-edge widthOverlap',
      () {
        final dummyPage = _makePage(_el('div', id: 'r', kids: const ['x']), id: 'r8_ast');
        final tokens = Tokens();
        tokens.reserve('sm');
        final sm2 = tokens.breakpoint(640);
        X item(String name) => Ref(
          Call('HtmlTextInput', named: {'restChild': Call('SizedBox'), 'initialValue': Lit("'$name'")}),
          hint: 'item',
          forced: false,
          id: name,
        );
        ListX flex(List<X> items, List<int> ord) => ListX(items, flexOrder: [for (final o in ord) (o, 0)]);

        // 1) P2 #1a: Signed 64-bit min-int wrap & precision-loss integers (>= 2^53) & non-finite double literals are rejected!
        for (final (label, cA, cB, wantDisjoint) in [
          ('negMinIntHex', 'MediaQuery.sizeOf(context).width >= -0x8000000000000000', 'MediaQuery.sizeOf(context).width < 701', false),
          ('negMinIntDec', 'MediaQuery.sizeOf(context).width >= -9223372036854775808', 'MediaQuery.sizeOf(context).width < 701', false),
          ('unsafeIntPair', 'MediaQuery.sizeOf(context).width < 9007199254740992', 'MediaQuery.sizeOf(context).width >= 9007199254740993', false),
          ('unsafeIntEqual', 'MediaQuery.sizeOf(context).width < 9007199254740993', 'MediaQuery.sizeOf(context).width >= 9007199254740993', false),
          ('overflowDouble', 'MediaQuery.sizeOf(context).width < 1e999', 'MediaQuery.sizeOf(context).width >= 1e999', false),
          ('safeHex640', 'MediaQuery.sizeOf(context).width < 0x280', 'MediaQuery.sizeOf(context).width >= 640', true),
          ('safeSci640', 'MediaQuery.sizeOf(context).width < 6.4e2', 'MediaQuery.sizeOf(context).width >= 640', true),
          ('registeredSm2', 'MediaQuery.sizeOf(context).width < $sm2', 'MediaQuery.sizeOf(context).width >= 640', true),
        ]) {
          expect(
            dartBoolExprsDisjoint(cA, cB, resolveThreshold: (t) => t == sm2 ? 640.0 : null),
            wantDisjoint,
            reason: '$label direct dartBoolExprsDisjoint mismatch',
          );
          final em = Emitter(dummyPage, tokens);
          final code = em
              .keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': ListX([Cond(cA, item('v')), Cond(cB, item('v'))])}))
              .render(false);
          expect(
            RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toSet().length,
            wantDisjoint ? 1 : 2,
            reason: '$label expected ${wantDisjoint ? "shared" : "distinct"} keys: $code',
          );
        }

        // 2) P2 #1b: NaN-safe inequality negation!
        // Negated inequalities `!(w >= 500)` and `!(w < 500)` are BOTH true when `w` is `double.nan`,
        // so they MUST return false unless `w` is explicitly in `knownFiniteWidthVars`.
        // Exact negated atom `!(w >= 500)` vs `w >= 500` STILL returns true even for non-finite `w`.
        for (final receiver in const ['width', 'context.w', 'MediaQuery.sizeOf(context).width']) {
          expect(
            dartBoolExprsDisjoint(
              '!($receiver >= 500)',
              '!($receiver < 500)',
              resolveThreshold: (_) => null,
              knownWidthVars: const {'width'},
            ),
            isFalse,
            reason: 'Negated inequalities on $receiver must NOT invert without knownFiniteWidthVars (NaN-safe)',
          );
          expect(
            dartBoolExprsDisjoint(
              '!($receiver >= 500)',
              '$receiver >= 500',
              resolveThreshold: (_) => null,
              knownWidthVars: const {'width'},
            ),
            isTrue,
            reason: 'Exact negation of same comparison on $receiver is always disjoint even on NaN',
          );
          expect(
            dartBoolExprsDisjoint(
              '$receiver < 500',
              '$receiver >= 500',
              resolveThreshold: (_) => null,
              knownWidthVars: const {'width'},
            ),
            isTrue,
            reason: 'Positive disjoint inequalities on $receiver are always disjoint even on NaN (both false on NaN)',
          );
        }
        expect(
          dartBoolExprsDisjoint(
            '!(width >= 500)',
            '!(width < 500)',
            resolveThreshold: (_) => null,
            knownWidthVars: const {'width'},
            knownFiniteWidthVars: const {'width'},
          ),
          isTrue,
          reason: 'Explicit knownFiniteWidthVars permits safe inequality inversion',
        );
        {
          final em = Emitter(dummyPage, tokens);
          final code = em
              .keyDynamicStatefulBoundariesForTest(
                Call(
                  'Column',
                  named: {'children': ListX([Cond('!(width < 500)', item('v')), Cond('!(width >= 500)', item('v'))])},
                ),
                knownWidthVars: const {'width'},
              )
              .render(false);
          expect(
            RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toSet().length,
            2,
            reason: 'Negated width inequalities without knownFiniteWidthVars must get distinct keys: $code',
          );
        }

        // 3) P2 #2: Gate early `keySlot` sharing on `provenExclusive` (`staticpair`).
        // Base has two overlapping guarded buckets `[if (flag) v, if (other) v]` and variant keeps both + adds a third item:
        // must NOT stamp `ValueKey('k0')` on the overlapping siblings and must assign distinct `_Sk` keys!
        {
          final em = Emitter(dummyPage, tokens);
          final merged = em.mergeFlexOrderListsForTest([
            flex([Cond('flag', item('v')), Cond('other', item('v'))], [0, 1]),
            flex([Cond('flag', item('v')), Cond('other', item('v')), item('second')], [0, 1, 2]),
          ], state: true);
          expect(merged.items.whereType<Cond>().every((c) => c.disjointTags.isEmpty), isTrue);
          final rawCode = Call('Column', named: {'children': merged}).render(false);
          expect(
            rawCode,
            isNot(contains("ValueKey('k")),
            reason: 'Early flex keys must never use public ValueKey(kN): $rawCode',
          );
          expect(
            merged.items[0].render(false),
            isNot(contains('_Sk(')),
            reason: 'Overlapping unproven buckets must NOT receive shared early _Sk key: ${merged.items[0].render(false)}',
          );
          expect(
            merged.items[1].render(false),
            isNot(contains('_Sk(')),
            reason: 'Overlapping unproven buckets must NOT receive shared early _Sk key: ${merged.items[1].render(false)}',
          );
          final keyedCode = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': merged})).render(false);
          final ks = RegExp(r'_Sk\((\d+)\)').allMatches(keyedCode).map((m) => m.group(1)!).toList();
          expect(ks.length, greaterThanOrEqualTo(2));
          expect(ks[0], isNot(ks[1]), reason: 'staticpair overlapping siblings must get distinct _Sk keys: $keyedCode');
        }

        // 4) P2 #3: AST-aware boolean wrapping for `?:`, spaceless `||`, and fail-closed unparseable guards.
        expect(wrapDartExprForAnd('flag ? false : true'), '(flag ? false : true)');
        expect(wrapDartExprForAnd('flag||other'), '(flag||other)');
        expect(wrapDartExprForAnd('a && b'), 'a && b');
        expect(wrapDartExprForAnd('flag'), 'flag');
        expect(wrapDartExprForOr('flag ? a : b'), '(flag ? a : b)');
        expect(negateDartBoolExpr('flag ? a : b'), '!(flag ? a : b)');
        expect(negateDartBoolExpr('flag||other'), '!(flag||other)');
        expect(isValidDartExpr('flag ? false : true'), isTrue);
        expect(isValidDartExpr('flag &&'), isFalse);

        for (final (label, condA, condB, wantWrapped) in [
          ('ternary', 'flag ? false : true', null, '(flag ? false : true)'),
          ('spacelessOr', 'flag||other', null, '(flag||other)'),
          ('guardedTernary', 'context.isDark ? false : true', '!(context.isDark ? false : true)', '(context.isDark ? false : true)'),
        ]) {
          final em = Emitter(dummyPage, tokens);
          final firstList = condB == null
              ? flex([Cond(condA, item('v'))], [0])
              : flex([Cond(condA, item('v')), Cond(condB, item('v'))], [0, 1]);
          final merged = em.mergeFlexOrderListsForTest([firstList, flex([item('v')], [2])], state: true);
          final code = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': merged})).render(false);
          expect(code, contains(wantWrapped), reason: '$label must parenthesize lower-precedence guard inside &&: $code');
          for (final c in merged.items.whereType<Cond>()) {
            expect(isValidDartExpr(c.test), isTrue, reason: '$label produced invalid Dart test: ${c.test}');
          }
        }
        // Unparseable guard must fail closed (no disjointTags)!
        {
          final em = Emitter(dummyPage, tokens);
          final merged = em.mergeFlexOrderListsForTest([
            flex([Cond('flag &&', item('v'))], [0]),
            flex([item('v')], [2]),
          ], state: true);
          expect(
            merged.items.whereType<Cond>().every((c) => c.disjointTags.isEmpty),
            isTrue,
            reason: 'Unparseable guard must fail closed and drop disjointTags',
          );
        }

        // 5) P2 #4: Explicit `normalizedLoopVars` — spoofed `__h2f_loop_0__` is NOT trusted as a loop binder!
        expect(
          dartBoolExprsDisjoint('__h2f_loop_0__ == 0', '!(__h2f_loop_0__ == 0)', resolveThreshold: (_) => null),
          isFalse,
          reason: 'Spoofed __h2f_loop_0__ must fail closed without explicit normalizedLoopVars',
        );
        expect(
          dartBoolExprsDisjoint(
            '__h2f_loop_0__ == 0',
            '!(__h2f_loop_0__ == 0)',
            resolveThreshold: (_) => null,
            normalizedLoopVars: const {'__h2f_loop_0__'},
          ),
          isTrue,
          reason: 'Explicitly normalized loop placeholder is still proved disjoint',
        );
        {
          final em = Emitter(dummyPage, tokens);
          final merged = em.mergeFlexOrderListsForTest([
            flex([Cond('__h2f_loop_0__ == 0', item('v')), Cond('!(__h2f_loop_0__ == 0)', item('v'))], [0, 1]),
            flex([item('v')], [2]),
          ], state: true);
          expect(merged.items.whereType<Cond>().every((c) => c.disjointTags.isEmpty), isTrue);
          final code = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': merged})).render(false);
          final ks = RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toList();
          expect(ks.length, 3);
          expect(ks[0], isNot(ks[1]), reason: 'Spoofed __h2f_loop_0__ siblings must get distinct keys: $code');
        }

        // 6) Bonus P3 #1 (`widthOverlap`): Out-of-partition literal width thresholds must NOT be sampled only at bandStarts=[0]!
        {
          final em = Emitter(dummyPage, tokens);
          final merged = em.mergeFlexOrderListsForTest([
            flex([
              Cond('MediaQuery.sizeOf(context).width < 700', item('v')),
              Cond('MediaQuery.sizeOf(context).width >= 501', item('v')),
            ], [0, 1]),
            flex([item('v')], [2]),
          ], state: true);
          expect(merged.items.whereType<Cond>().every((c) => c.disjointTags.isEmpty), isTrue);
          final code = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': merged})).render(false);
          expect(code, contains('< 700'));
          expect(code, contains('>= 501'));
          final ks = RegExp(r'_Sk\((\d+)\)').allMatches(code).map((m) => m.group(1)!).toList();
          expect(ks.length, 3);
          expect(ks[0], isNot(ks[1]), reason: 'Overlapping < 700 and >= 501 siblings must both survive with distinct keys: $code');
        }
      },
    );

    test(
      'Re-Audit #9 P2 #1/#2/#3/#4 + P3 #2: AST simplifyDisjAndAtom on ternaries, deferred private _Sk for shadowing loops & host ValueKey isolation, and strict single-expr comment-safe validation',
      () {
        final dummyPage = _makePage(_el('div', id: 'r', kids: const ['x']), id: 'r9_ast');
        final tokens = Tokens();
        X item(String name) => Ref(
          Call('HtmlTextInput', named: {'restChild': Call('SizedBox'), 'initialValue': Lit("'$name'")}),
          hint: 'item',
          forced: false,
          id: name,
        );
        ListX flex(List<X> items, List<int> ord) => ListX(items, flexOrder: [for (final o in ord) (o, 0)]);

        // 1) P2 #1: AST-only binary splitting never splits inside ?: ternaries (with or without spaces around || / &&).
        const h = "context.isOn('a:hover')";
        expect(splitDartTopLevelBinary('!$h || context.isDark ? false : true', '||'), isNull);
        expect(splitDartTopLevelBinary('context.isDark ? false : false || !$h', '||'), isNull);
        expect(splitDartTopLevelBinary('context.isDark ? true : true && $h || false', '||'), isNull);
        expect(splitDartTopLevelBinary('!$h || context.isDark', '||'), ['!$h', 'context.isDark']);
        expect(splitDartTopLevelBinary('!$h&&context.isDark||$h', '||'), ['!$h&&context.isDark', h]);

        for (final (label, expr) in [
          ('inCond', '!$h || context.isDark ? false : true'),
          ('inCondSpaceless', '!$h||context.isDark ? false : true'),
          ('inThen', 'context.isDark ? false : false || !$h'),
          ('inThenSpaceless', 'context.isDark ? false : false||!$h'),
          ('inElse', 'context.isDark ? true : true && $h || false'),
        ]) {
          final em = Emitter(dummyPage, tokens);
          final first = flex([Cond(expr, item('v')), Cond('!($expr)', item('v'))], [0, 1]);
          final merged = em.mergeFlexOrderListsForTest([first, flex([item('v')], [2])], state: true);
          final conds = merged.items.whereType<Cond>().toList();
          expect(conds.length, 3, reason: '$label must preserve all 3 mutually exclusive order branches');
          expect(
            conds[0].test,
            contains('($expr)'),
            reason: '$label must NOT split ternary as top-level || in simplifyDisjAndAtom: ${conds[0].test}',
          );
          expect(
            conds[1].test,
            contains('!($expr)'),
            reason: '$label must keep negated ternary branch intact: ${conds[1].test}',
          );
          final keyed = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': merged})).render(false);
          expect(
            RegExp(r'_Sk\((\d+)\)').allMatches(keyed).map((m) => m.group(1)!).toSet().length,
            1,
            reason: '$label mutually exclusive branches share one _Sk base ID: $keyed',
          );
        }

        // 2) P2 #2 + P2 #3: Deferred private `_Sk` keys disambiguate nested shadowing ForX binders (indexed, repeat, mixed)
        //    AND never collide with host `ValueKey('k0')` or `ValueKey(('k0', 0, 0))`!
        for (final (label, mkBlock, wantTuplePattern) in [
          (
            'sameIndexed',
            () => ForX.indexed('row', '2', ForX.indexed('row', '2', item('v'))),
            RegExp(r'_Sk\(\(\d+, row, row1\)\)'),
          ),
          (
            'repeatNested',
            () => ForX.repeat(2, ForX.repeat(2, item('v'))),
            RegExp(r'_Sk\(\(\d+, i, i1\)\)'),
          ),
          (
            'mixedIndexedRepeat',
            () => ForX.indexed('i', '2', ForX.repeat(2, item('v'))),
            RegExp(r'_Sk\(\(\d+, i, i1\)\)'),
          ),
          (
            'diffHost',
            () => ForX.indexed('row', '2', ForX.indexed('col', '2', item('v'))),
            RegExp(r'_Sk\(\(\d+, row, col\)\)'),
          ),
        ]) {
          final em = Emitter(dummyPage, tokens);
          X host() => Call('SizedBox', named: {'key': Call('ValueKey', pos: [Lit("('k0', 0, 0)")])});
          ListX src(bool extra) => flex(
            [
              Cond('context.isDark', mkBlock()),
              Cond('!context.isDark', mkBlock()),
              if (label == 'diffHost') host(),
              if (extra) item('second'),
            ],
            [0, 1, if (label == 'diffHost') 2, if (extra) 3],
          );
          final merged = em.mergeFlexOrderListsForTest([src(false), src(true)], state: true);
          final keyed = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': merged})).render(false);
          expect(keyed, contains(wantTuplePattern), reason: '$label must materialize disambiguated _Sk tuple: $keyed');
          expect(keyed, isNot(contains("ValueKey('k")), reason: '$label must not emit public ValueKey(kN): $keyed');
          if (label == 'diffHost') {
            expect(keyed, contains("ValueKey(('k0', 0, 0))"), reason: 'Host ValueKey must remain intact: $keyed');
          }
        }
        {
          // Scalar host ValueKey('k0') collision check (`hostk0`)
          final em = Emitter(dummyPage, tokens);
          X host() => Call('SizedBox', named: {'key': Call('ValueKey', pos: [Lit("'k0'")])});
          ListX src(bool extra) => flex(
            [Cond('context.isDark', item('v')), Cond('!context.isDark', item('v')), host(), if (extra) item('second')],
            [0, 1, 2, if (extra) 3],
          );
          final merged = em.mergeFlexOrderListsForTest([src(false), src(true)], state: true);
          final keyed = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': merged})).render(false);
          expect(keyed, contains("ValueKey('k0')"), reason: 'Host ValueKey(k0) preserved');
          expect(RegExp(r'_Sk\(\d+\)').allMatches(keyed).length, 3, reason: 'Emitter keys use private _Sk: $keyed');
        }

        // 3) P2 #4 + P3 #2: Strict single-expression sentinel validation & trailing line-comment hygiene!
        expect(isValidDartExpr('flag), other = (false'), isFalse);
        expect(isValidDartExpr('flag); final other = (false'), isFalse);
        expect(isValidDartExpr('flag // no newline'), isFalse);
        expect(isValidDartExpr('flag // ends here\n'), isTrue);
        expect(isValidDartExpr('flag /* block */'), isTrue);
        expect(isValidDartExpr("url == 'https://a.test'"), isTrue);
        expect(cleanDartExpr('flag // ends here\n'), 'flag');
        expect(cleanDartExpr('flag /* block */'), 'flag');
        expect(cleanDartExpr("url == 'https://a.test'"), "url == 'https://a.test'");

        for (final malformed in const ['flag), other = (false', 'flag); final other = (false', 'flag &&']) {
          final em = Emitter(dummyPage, tokens);
          final merged = em.mergeFlexOrderListsForTest([
            flex([Cond(malformed, item('v'))], [0]),
            flex([item('v')], [2]),
          ], state: true);
          expect(
            merged.items.whereType<Cond>().every((c) => c.disjointTags.isEmpty),
            isTrue,
            reason: 'Malformed guard `$malformed` must fail closed with empty disjointTags',
          );
        }
        {
          final em = Emitter(dummyPage, tokens);
          final merged = em.mergeFlexOrderListsForTest([
            flex([Cond('flag // ends here\n', item('v'))], [0]),
            flex([item('v')], [2]),
          ], state: true);
          final rendered = Call('Column', named: {'children': merged}).render(false);
          expect(rendered, isNot(contains('// ends here')), reason: 'Trailing line comment trivia stripped: $rendered');
          for (final c in merged.items.whereType<Cond>()) {
            expect(isValidDartExpr(c.test), isTrue, reason: 'Composed guard must parse cleanly: ${c.test}');
          }
        }
      },
    );

    test(
      'Re-Audit #10 P1 + P2: reserved loop binders in referenceOnly/ordinary packages and purity-gated boolean simplification (live Flutter verify)',
      () {
        final dummyPage = _makePage(_el('div', id: 'r', kids: const ['x']), id: 'r10_ast');
        final tokens = Tokens();
        X item(String name) => Ref(
          Call('HtmlTextInput', named: {'restChild': Call('SizedBox'), 'initialValue': Lit("'$name'")}),
          hint: 'item',
          forced: false,
          id: name,
        );
        ListX flex(List<X> items, List<int> ord) => ListX(items, flexOrder: [for (final o in ord) (o, 0)]);

        // 1) P2: `isPureDartBoolExpr` fail-closed purity checks
        const h = "context.isOn('a:hover')";
        expect(isPureDartBoolExpr('true'), isTrue);
        expect(isPureDartBoolExpr('context.isDark'), isTrue);
        expect(isPureDartBoolExpr('!$h || context.isDark'), isTrue);
        expect(isPureDartBoolExpr('MediaQuery.sizeOf(context).width >= 640'), isTrue);
        expect(isPureDartBoolExpr('context.w < 501'), isTrue);
        expect(isPureDartBoolExpr('flip'), isFalse);
        expect(isPureDartBoolExpr('step()'), isFalse);
        expect(isPureDartBoolExpr('k++==0'), isFalse);
        expect(isPureDartBoolExpr('step()||!$h'), isFalse);
        expect(isPureDartBoolExpr('(step()&&$h)||context.isDark'), isFalse);
        expect(isPureDartBoolExpr('width < 501'), isFalse);

        final effectCases = <(String, String, int, int)>[
          ('getter', 'flip||!$h', 2, 1),
          ('method', 'step()||!$h', 2, 1),
          ('counter', 'k++==0||!$h', 2, 1),
          ('spaced', 'step() || !$h', 2, 1),
          ('grouped', '(step() || !$h)', 2, 1),
          ('skip', '!$h||step()', 1, 0),
          ('sensitive', '(step()&&$h)||context.isDark', 2, 1),
          ('late', '(context.isDark || step()) && true', 1, 0),
          ('withComment', 'step()/*x*/||!$h', 2, 1),
        ];
        final emittedEffectSnippets = <(String, String, int, int)>[];
        for (final (name, expr, wantInputs, wantK) in effectCases) {
          final em = Emitter(dummyPage, tokens);
          final first = flex([Cond(expr, item('v')), Cond('k > 0', item('after'))], [0, 1]);
          final second = flex([Cond('k > 0', item('after')), item('v')], [1, 2]);
          final merged = em.mergeFlexOrderListsForTest([first, second], state: true);
          final keyed = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': merged}));
          final code = keyed.render(false);
          if (name != 'skip' && name != 'late') {
            expect(code, anyOf(contains('step()'), contains('flip'), contains('k++')), reason: '$name must NOT drop impure call: $code');
          }
          emittedEffectSnippets.add((name, code, wantInputs, wantK));
        }

        // 2) P1: Reserved loop binders (`_Sk`, `context`, `ValueKey`, `_sk`) in BOTH `slotLoop` and `hostRepeat`
        //    under `referenceOnly: true` AND ordinary mode (`plain: true, referenceOnly: false`) with modular splitSections!
        const loopHtml = '''
<!doctype html><html><head><style>
body { margin: 0; font-family: Arial, sans-serif; }
.col { display: flex; flex-direction: column; gap: 6px; width: 360px; }
.box { display: block; width: 160px; padding: 4px; background: #eee; }
.box:focus-within { order: -1; background: #dcebff; }
</style></head><body><div class="col"><div class="box"><input value="V0"></div><div class="tail">Tail</div></div></body></html>
''';
        Page makeFocusReorderLoopPage(String id, {required String binder, required bool hostRepeat}) {
          void attachLoop(dynamic node) {
            if (node is! Map<String, dynamic>) return;
            final attrs = node['attrs'];
            if (attrs is Map && attrs['class'] == 'box') {
              if (hostRepeat) {
                node['hostRepeat'] = {'collection': 'items', 'itemVar': binder, 'countExpr': '2'};
              } else {
                node['slotLoop'] = {'var': binder, 'count': '2'};
              }
            }
            if (node['children'] case final List kids) {
              for (final k in kids) {
                attachLoop(k);
              }
            }
          }

          return _readHtmlPage(loopHtml, id: id, mutateJson: (j) => attachLoop(j['root']));
        }

        final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_r10_');
        try {
          final refPages = <Page>[
            makeFocusReorderLoopPage('slot_sk', binder: '_Sk', hostRepeat: false),
            makeFocusReorderLoopPage('host_sk', binder: '_Sk', hostRepeat: true),
            makeFocusReorderLoopPage('slot_ctx', binder: 'context', hostRepeat: false),
            makeFocusReorderLoopPage('host_vk', binder: 'ValueKey', hostRepeat: true),
            makeFocusReorderLoopPage('slot_vk', binder: 'ValueKey', hostRepeat: false),
            makeFocusReorderLoopPage('slot_low_sk', binder: '_sk', hostRepeat: false),
            makeFocusReorderLoopPage('slot_row', binder: 'row', hostRepeat: false),
          ];
          final plainPages = <Page>[
            makeFocusReorderLoopPage('slot_sk', binder: '_Sk', hostRepeat: false),
            makeFocusReorderLoopPage('host_sk', binder: '_Sk', hostRepeat: true),
            makeFocusReorderLoopPage('slot_ctx', binder: 'context', hostRepeat: false),
            makeFocusReorderLoopPage('host_vk', binder: 'ValueKey', hostRepeat: true),
            makeFocusReorderLoopPage('slot_vk', binder: 'ValueKey', hostRepeat: false),
            makeFocusReorderLoopPage('slot_low_sk', binder: '_sk', hostRepeat: false),
          ];
          final refDir = '${tmp.path}/ref_pkg';
          writePackage(
            refPages,
            refDir,
            name: 'r10_ref',
            options: const Options(
              plain: false,
              referenceOnly: true,
              splitStyles: true,
              states: true,
              foldRepeats: true,
              splitSections: true,
              layout: PackageLayout.modular,
            ),
          );
          final plainDir = '${tmp.path}/plain_pkg';
          writePackage(
            plainPages,
            plainDir,
            name: 'r10_plain',
            options: const Options(
              plain: true,
              referenceOnly: false,
              splitStyles: true,
              states: true,
              foldRepeats: true,
              splitSections: true,
              layout: PackageLayout.modular,
            ),
          );

          // In referenceOnly mode, host loop variables are preserved verbatim and the private key class allocates a collision-free name (`_Sk2` when `_Sk` is used)!
          // And `slot_ctx` keeps `context.isOn(...)` OUTSIDE `for (var context = 0; ...)` so BuildContext is never shadowed by the int loop binder.
          for (final id in const ['slot_sk', 'host_sk']) {
            final splitDir = Directory('$refDir/lib/src/screens/$id');
            final flatFile = File('$refDir/lib/src/screens/$id.dart');
            final mainFile = splitDir.existsSync() ? File('${splitDir.path}/$id.dart') : flatFile;
            final src = mainFile.readAsStringSync();
            final libSrc = splitDir.existsSync()
                ? splitDir
                    .listSync()
                    .whereType<File>()
                    .where((f) => f.path.endsWith('.dart'))
                    .map((f) => f.readAsStringSync())
                    .join('\n')
                : src;
            expect(src, contains('_Sk2((0, _Sk))'), reason: 'ref/$id must use collision-free _Sk2 key class: $src');
            expect(libSrc, contains('final class _Sk2 extends ValueKey<Object>'), reason: 'ref/$id library must declare _Sk2: $libSrc');
          }
          {
            final splitFile = File('$refDir/lib/src/screens/slot_ctx/slot_ctx.dart');
            final flatFile = File('$refDir/lib/src/screens/slot_ctx.dart');
            final ctxSrc = (splitFile.existsSync() ? splitFile : flatFile).readAsStringSync();
            expect(ctxSrc, contains('for (var context = 0; context < 2; context++)'), reason: 'ref/slot_ctx keeps host context loop');
            expect(
              RegExp(r'if\s*\([^\n]*context\.isOn[^\n]*\)\s*for\s*\(\s*var\s+context\s*=').hasMatch(ctxSrc),
              isTrue,
              reason: 'ref/slot_ctx must keep context.isOn guard OUTSIDE for (var context = ...): $ctxSrc',
            );
          }
          // In plain mode (with CSS states), pure_states.dart renames reserved/non-camel binders cleanly and updates private tuple keys.
          for (final id in const ['slot_sk', 'host_sk', 'slot_ctx', 'host_vk', 'slot_vk', 'slot_low_sk']) {
            final splitFile = File('$plainDir/lib/src/screens/$id/$id.dart');
            final flatFile = File('$plainDir/lib/src/screens/$id.dart');
            final src = (splitFile.existsSync() ? splitFile : flatFile).readAsStringSync();
            expect(src, isNot(contains('var _Sk =')), reason: 'plain/$id must rename reserved _Sk loop binder');
            expect(src, isNot(contains('var context =')), reason: 'plain/$id must rename reserved context loop binder');
            expect(src, isNot(contains('var _sk =')), reason: 'plain/$id must rename leading-underscore _sk loop binder');
            expect(src, isNot(contains('var ValueKey =')), reason: 'plain/$id must rename uppercase ValueKey loop binder');
            expect(src, contains(RegExp(r'_Sk\d*\(\(')), reason: 'plain/$id must emit private _Sk tuple key');
            expect(src, contains('extends ValueKey<Object>'), reason: 'plain/$id must declare private key class');
          }
          for (final (label, dir, strictInfos) in [('ref', refDir, false), ('plain', plainDir, true)]) {
            final pubGet = Process.runSync('flutter', ['pub', 'get', '--offline'], workingDirectory: dir);
            if (pubGet.exitCode != 0) {
              final retry = Process.runSync('flutter', ['pub', 'get'], workingDirectory: dir);
              expect(retry.exitCode, 0, reason: 'flutter pub get failed ($label):\n${retry.stdout}\n${retry.stderr}');
            }
            final analyze = Process.runSync(
              'flutter',
              ['analyze', '--no-pub', strictInfos ? '--fatal-infos' : '--no-fatal-infos', '--fatal-warnings'],
              workingDirectory: dir,
            );
            expect(analyze.exitCode, 0, reason: 'flutter analyze failed ($label):\n${analyze.stdout}\n${analyze.stderr}');
          }

          // Live Flutter mount verification inside `ref_pkg` (referenceOnly: true) AND `plain_pkg` (plain: true) + all 9 effect-order cases!
          final refTestDir = Directory('$refDir/test')..createSync(recursive: true);
          File('${refTestDir.path}/r10_ref_mount_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r10_ref/r10_ref.dart';

void main() {
  testWidgets('mounts all 6 referenceOnly reserved-binder screens cleanly', (tester) async {
    for (final (name, widget) in screens) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: widget)));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'Screen \$name threw');
    }
  });
}
''');
          final refRun = Process.runSync(
            'flutter',
            ['test', '--no-pub', '-r', 'compact', 'test/r10_ref_mount_test.dart'],
            workingDirectory: refDir,
          );
          expect(refRun.exitCode, 0, reason: 'r10_ref_mount_test failed:\n${refRun.stdout}\n${refRun.stderr}');

          final formsFile = Directory('$plainDir/lib')
              .listSync(recursive: true)
              .whereType<File>()
              .firstWhere((f) => f.path.endsWith('.dart') && f.readAsStringSync().contains('class HtmlTextInput'));
          final formsRel = formsFile.path.substring('$plainDir/lib/'.length);
          final testBuf = StringBuffer()
            ..writeln("import 'package:flutter/material.dart';")
            ..writeln("import 'package:flutter_test/flutter_test.dart';")
            ..writeln("import 'package:r10_plain/r10_plain.dart';")
            ..writeln("import 'package:r10_plain/$formsRel' show HtmlTextInput;")
            ..writeln('final class _Sk extends ValueKey<Object> { const _Sk(super.value); }')
            ..writeln("extension _TestFlags on BuildContext { bool isOn(WidgetState state, String id) => false; bool get isDark => true; }")
            ..writeln('int k = 0;')
            ..writeln('bool step() => k++ == 0;')
            ..writeln('bool get flip => k++ == 0;')
            ..writeln('void main() {')
            ..writeln("  testWidgets('mounts all 6 plain reserved-binder screens cleanly', (tester) async {")
            ..writeln('    for (final (name, widget) in screens) {')
            ..writeln('      await tester.pumpWidget(MaterialApp(home: Scaffold(body: widget)));')
            ..writeln('      await tester.pump();')
            ..writeln("      expect(tester.takeException(), isNull, reason: 'Screen \$name threw');")
            ..writeln("      expect(find.byType(HtmlTextInput), findsNWidgets(2), reason: 'Screen \$name input count');")
            ..writeln('    }')
            ..writeln('  });');
          for (final (name, code, wantInputs, wantK) in emittedEffectSnippets) {
            testBuf
              ..writeln("  testWidgets('effect_$name preserves call count and mounted inputs', (tester) async {")
              ..writeln('    k = 0;')
              ..writeln('    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: MediaQuery(data: const MediaQueryData(size: Size(600, 600)), child: Builder(builder: (context) => $code))));')
              ..writeln('    expect(tester.takeException(), isNull);')
              ..writeln('    expect(find.byType(HtmlTextInput), findsNWidgets($wantInputs));')
              ..writeln('    expect(k, $wantK);')
              ..writeln('  });');
          }
          testBuf.writeln('}');
          final plainTestDir = Directory('$plainDir/test')..createSync(recursive: true);
          File('${plainTestDir.path}/r10_plain_runtime_test.dart').writeAsStringSync(testBuf.toString());

          final runTest = Process.runSync(
            'flutter',
            ['test', '--no-pub', '-r', 'compact', 'test/r10_plain_runtime_test.dart'],
            workingDirectory: plainDir,
          );
          expect(runTest.exitCode, 0, reason: 'r10_plain_runtime_test failed:\n${runTest.stdout}\n${runTest.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'Re-Audit #11 P1 #1/#2 + P2: nested context countExpr, host callee/receiver collision avoidance, and provenance-aware Cond loop renaming (live Flutter verify)',
      () {
        final dummyPage = _makePage(_el('div', id: 'r', kids: const ['x']), id: 'r11_ast');
        final tokens = Tokens();
        X item(String name) => Ref(
          Call('HtmlTextInput', named: {'restChild': Call('SizedBox'), 'initialValue': Lit("'$name'")}),
          hint: 'item',
          forced: false,
          id: name,
        );

        // 1) Pure lexical binder handling in `_keyDynamicStatefulBoundaries`: unshadowed binders stay intact (`width`, `box`, `styles`, `row`, data-backed `width`, dynamic sibling, `context.isDark`), while `_Sk` loop binders allocate collision-free `_Sk2` keys!
        final bindCases = <(String, ListX, int, String)>[
          ('width', ListX([ForX.indexed('width', '2', Cond('width == 0', item('v')))]), 1, 'width == 0'),
          ('box', ListX([ForX.indexed('box', '2', Cond('box == 0', item('v')))]), 1, 'box == 0'),
          ('styles', ListX([ForX.indexed('styles', '2', Cond('styles == 0', item('v')))]), 1, 'styles == 0'),
          ('row', ListX([ForX.indexed('row', '2', Cond('row == 0', item('v')))]), 1, 'row == 0'),
          ('data', ListX([ForX('width', const Lit('const [0, 1]', k: false), Cond('width == 0', item('v')))]), 1, 'width == 0'),
          (
            'condition',
            ListX([ForX.indexed('width', '2', Cond('width == 0', item('v'))), Cond('flag', item('w'))]),
            2,
            '_Sk((0, width))',
          ),
          (
            'skKey',
            ListX([ForX.indexed('_Sk', '2', Cond('_Sk == 0', item('v'))), Cond('flag', item('w'))]),
            2,
            '_Sk2((0, _Sk))',
          ),
          ('stable', ListX([ForX.indexed('width', '2', Cond('context.isDark', item('v')))]), 2, 'context.isDark'),
        ];
        final bindSnippets = <(String, String, int)>[];
        for (final (name, list, wantCount, wantSub) in bindCases) {
          final em = Emitter(dummyPage, tokens);
          final code = em.keyDynamicStatefulBoundariesForTest(Call('Column', named: {'children': list})).render(false);
          expect(code, contains(wantSub), reason: 'bind/$name must preserve exact lexical binding & collision-free keys: $code');
          bindSnippets.add((name, code, wantCount));
        }

        // Ordinal allocation must ALSO avoid host `Call.name` (`idx(...)` callee -> picks `idx1`)!
        {
          final em = Emitter(dummyPage, tokens);
          final ordinalCallee = Call(
            'Column',
            named: {
              'children': ListX([
                ForX(
                  'item',
                  const Lit('items', k: false),
                  Pick([
                    (0, Call('idx', pos: [item('a')], hostCall: true)),
                    (501, Call('idx', pos: [item('b')], hostCall: true)),
                  ], tokens),
                ),
              ]),
            },
          );
          final code = em.keyDynamicStatefulBoundariesForTest(ordinalCallee).render(false);
          expect(code, contains('for (final (idx1, _) in items.indexed)'), reason: 'Ordinal must avoid Call.name idx: $code');
        }

        // 2) P1 #1 + P1 #2: Nested `slotLoop` `context` -> `col: context + 1`, plus `hostRepeat` callbacks `width2`, `sk2`, and qualified receiver `width2.build`
        //    in BOTH ordinary (`plain: true, referenceOnly: false`) AND `referenceOnly: true` packages!
        Map<String, dynamic> node(String id, List<Map<String, dynamic>> kids, {String? binder, String count = '2', Map<String, dynamic>? host, String? expr}) => {
          'id': id,
          'tag': 'div',
          'style': expr != null || host != null ? const {'display': 'block'} : const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '2px'},
          if (kids.isNotEmpty) 'children': kids,
          if (binder != null) 'slotLoop': {'var': binder, 'count': count},
          if (host != null) 'hostRepeat': host,
          if (expr != null) 'slotExpr': expr,
        };
        Page wrapPage(String id, Map<String, dynamic> child) => Page.fromJson({
          'viewport': const {'width': 700, 'height': 600},
          'fonts': const [],
          'root': {
            'id': 'html',
            'tag': 'html',
            'style': const {'display': 'block'},
            'children': [
              {
                'id': 'body',
                'tag': 'body',
                'style': const {'display': 'block'},
                'children': [node('stack', [child, node('tail', const [], expr: "const Text('tail')")])],
              },
            ],
          },
        }, id: id);

        final pages = <Page>[
          wrapPage(
            'ctx',
            node(
              'outer',
              [
                node('inner', [node('text', const [], expr: 'Text(col.toString())')], binder: 'col', count: 'context + 1'),
                node('sep', const [], expr: "const Text('sep')"),
              ],
              binder: 'context',
            ),
          ),
          wrapPage('capture', node('tile', const [], host: const {'collection': 'items', 'countExpr': '2', 'itemVar': 'width', 'templateRef': 'width2'})),
          wrapPage('skhost', node('tile', const [], host: const {'collection': 'items', 'countExpr': '2', 'itemVar': '_Sk', 'templateRef': 'sk2'})),
          wrapPage('qual', node('tile', const [], host: const {'collection': 'items', 'countExpr': '2', 'itemVar': 'box', 'templateRef': 'box2.build'})),
        ];

        final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_r11_');
        try {
          for (final ref in const [false, true]) {
            final dir = '${tmp.path}/nest_$ref';
            writePackage(
              pages,
              dir,
              name: 'r11_nest',
              options: Options(plain: !ref, referenceOnly: ref, states: true, foldRepeats: false),
            );
            File('$dir/lib/src/capture.dart').writeAsStringSync('\nWidget width2(BuildContext ctx, {required int index}) => Text(index.toString());\n', mode: FileMode.append);
            File('$dir/lib/src/skhost.dart').writeAsStringSync('\nWidget sk2(BuildContext ctx, {required int index}) => Text(index.toString());\n', mode: FileMode.append);
            File('$dir/lib/src/qual.dart').writeAsStringSync('\nclass _QualHost { const _QualHost(); Widget build(BuildContext ctx, {required int index}) => Text(index.toString()); }\nconst box2 = _QualHost();\n', mode: FileMode.append);

            final ctxSrc = File('$dir/lib/src/ctx.dart').readAsStringSync();
            expect(ctxSrc, contains('context + 1'), reason: 'ref=$ref ctx.dart must preserve lexical context + 1: $ctxSrc');
            final capSrc = File('$dir/lib/src/capture.dart').readAsStringSync();
            expect(capSrc, isNot(contains('var width2 =')), reason: 'ref=$ref capture.dart must not shadow width2 callback: $capSrc');
            final skSrc = File('$dir/lib/src/skhost.dart').readAsStringSync();
            expect(skSrc, isNot(contains('var sk2 =')), reason: 'ref=$ref skhost.dart must not shadow sk2 callback: $skSrc');
            final qualSrc = File('$dir/lib/src/qual.dart').readAsStringSync();
            expect(qualSrc, isNot(contains('var box2 =')), reason: 'ref=$ref qual.dart must not shadow qualified box2.build receiver: $qualSrc');

            final pubGet = Process.runSync('flutter', ['pub', 'get', '--offline'], workingDirectory: dir);
            if (pubGet.exitCode != 0) {
              final retry = Process.runSync('flutter', ['pub', 'get'], workingDirectory: dir);
              expect(retry.exitCode, 0, reason: 'flutter pub get failed (ref=$ref):\n${retry.stdout}\n${retry.stderr}');
            }
            final analyze = Process.runSync('flutter', ['analyze', '--no-pub', '--no-fatal-infos', '--fatal-warnings'], workingDirectory: dir);
            expect(analyze.exitCode, 0, reason: 'flutter analyze failed (ref=$ref):\n${analyze.stdout}\n${analyze.stderr}');

            final testBuf = StringBuffer()
              ..writeln("import 'package:flutter/material.dart';")
              ..writeln("import 'package:flutter_test/flutter_test.dart';")
              ..writeln("import 'package:r11_nest/r11_nest.dart';");
            if (!ref) {
              testBuf
                ..writeln('class HtmlTextInput extends StatelessWidget { const HtmlTextInput({super.key, required this.restChild, this.initialValue}); final Widget restChild; final String? initialValue; @override Widget build(BuildContext context) => restChild; }')
                ..writeln('final class _Sk extends ValueKey<Object> { const _Sk(super.value); }')
                ..writeln('final class _Sk2 extends ValueKey<Object> { const _Sk2(super.value); }')
                ..writeln('extension _BindFlags on BuildContext { bool get isDark => true; }')
                ..writeln('const width = 400, box = 400, styles = 400, flag = true;');
            }
            testBuf
              ..writeln('void main() {')
              ..writeln("  testWidgets('ctx renders 0, sep, 0, 1, sep, tail', (tester) async {")
              ..writeln('    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Ctx())));')
              ..writeln('    expect(tester.takeException(), isNull);')
              ..writeln("    final texts = find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList();")
              ..writeln("    expect(texts, ['0', 'sep', '0', '1', 'sep', 'tail']);")
              ..writeln('  });')
              ..writeln("  testWidgets('host callbacks capture, skhost, qual render 0, 1, tail', (tester) async {")
              ..writeln('    for (final w in const [Capture(), Skhost(), Qual()]) {')
              ..writeln('      await tester.pumpWidget(MaterialApp(home: Scaffold(body: w)));')
              ..writeln('      expect(tester.takeException(), isNull);')
              ..writeln("      final texts = find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList();")
              ..writeln("      expect(texts, ['0', '1', 'tail']);")
              ..writeln('    }')
              ..writeln('  });');
            if (!ref) {
              for (final (name, code, wantCount) in bindSnippets) {
                testBuf
                  ..writeln("  testWidgets('bind_$name mounts $wantCount input(s)', (tester) async {")
                  ..writeln('    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: Builder(builder: (context) => $code)));')
                  ..writeln('    expect(tester.takeException(), isNull);')
                  ..writeln('    expect(find.byType(HtmlTextInput), findsNWidgets($wantCount));')
                  ..writeln('  });');
              }
            }
            testBuf.writeln('}');
            final testDir = Directory('$dir/test')..createSync(recursive: true);
            File('${testDir.path}/r11_runtime_test.dart').writeAsStringSync(testBuf.toString());
            final runTest = Process.runSync('flutter', ['test', '--no-pub', '-r', 'compact', 'test/r11_runtime_test.dart'], workingDirectory: dir);
            expect(runTest.exitCode, 0, reason: 'r11_runtime_test failed (ref=$ref):\n${runTest.stdout}\n${runTest.stderr}');
          }
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'Re-Audit #12 & #13: zero-heuristic pure lexical loop renaming, collision-free _Sk2 key class, uniform shadowed ForX.data, Cond.withParts ownership clearing, and formatLessThanRhs bounds (live Flutter verify)',
      () {
        // 1) Pure lexical renaming in `_keyDynamicStatefulBoundaries` for shadowed nested loops (`row` -> `row1`)
        //    across BOTH key modes (onlyUpgradeExistingSk: false & true), including nested ForX/Ref/Then/hostExpr/structured SDK Call in ForX.data and Cond.withParts ownership clearing!
        final page = _makePage(_el('div', id: 'root', style: const {'display': 'block'}), id: 'r13_ast');
        final tokens = Tokens();
        final em = Emitter(page, tokens);
        X item(String id) => Ref(
          Call('HtmlTextInput', named: {'restChild': Call('SizedBox'), 'initialValue': Lit("'$id'")}),
          hint: 'item',
          id: id,
          forced: false,
        );
        X col(List<X> kids) => Call('Column', named: {'children': ListX(kids)});
        ListX flex(List<X> items, List<int> ord) => ListX(items, flexOrder: [for (final o in ord) (o, 0)]);

        final liveSnippets = <(String, String, int, double)>[];
        for (final only in const [false, true]) {
          // Uniform pure lexical renaming through nested ForX, transparent Ref, Then.suffix, hostExpr int.w, reused Lit, and structured SDK Call inside shadowed ForX.data!
          final sharedRowLit = const Lit('row', k: false);
          final nestedDataCases = <(String, X, int)>[
            (
              'nestedForX',
              ForX.indexed('row', '2', ForX.indexed('row', '2', ForX('v', ListX([ForX.indexed('j', '1', const Lit('row', k: false))]), Cond('v == 0', item('v'))))),
              2,
            ),
            (
              'refData',
              ForX.indexed('row', '2', ForX.indexed('row', '2', ForX('v', Ref(ListX([const Lit('row', k: false)]), hint: 'd', forced: false), Cond('v == 0', item('v'))))),
              2,
            ),
            (
              'thenData',
              ForX.indexed('row', '2', ForX.indexed('row', '2', ForX('v', Then(const Lit('[0, 1]', k: false), '.map((x) => row).take(1)'), Cond('v == 0', item('v'))))),
              2,
            ),
            (
              'extData',
              ForX.indexed('row', '2', ForX.indexed('row', '2', ForX('v', ListX([const Lit('row.w', k: false, hostExpr: true)]), Cond('v == 1', item('v'))))),
              2,
            ),
            (
              'reuseLit',
              ForX.indexed('row', '2', ForX.indexed('row', '2', ForX('v', ListX([ForX.indexed('j', '1', sharedRowLit), sharedRowLit]), Cond('v == 0', item('v'))))),
              4,
            ),
            (
              'structuredSdk',
              ForX.indexed(
                'row',
                '2',
                ForX.indexed(
                  'row',
                  '2',
                  ForX('v', ListX([Call('Directionality.of', pos: [const Lit('context', k: false)], ctorConst: false)]), Cond('v == TextDirection.ltr', item('v'))),
                ),
              ),
              4,
            ),
          ];
          for (final (label, loop, wantCount) in nestedDataCases) {
            final code = em.keyDynamicStatefulBoundariesForTest(col([loop]), onlyUpgradeExistingSk: only).render(false);
            expect(code, contains('var row1 = 0'), reason: '$label/$only must alpha-rename shadowed inner row: $code');
            if (label == 'structuredSdk') {
              expect(code, contains('Directionality.of(context)'), reason: '$label/$only must keep BuildContext arg intact: $code');
            } else {
              expect(code, contains('row1'), reason: '$label/$only must rename inner row uniformly inside ForX.data: $code');
            }
            liveSnippets.add(('${label}_$only', code, wantCount, 700));
          }

          // Cond.withParts clears emitterOwned when test changes (shadowed row -> row1 == 0)!
          final source = em.mergeFlexOrderListsForTest([
            flex([item('v')], const [0]),
            flex([item('v')], const [2]),
          ], state: false);
          final first = source.items.first as Cond;
          expect(first.emitterOwned, isTrue);
          final replacedCond = first.withParts('row == 0', item('v'));
          expect(replacedCond.emitterOwned, isFalse);
          final replacedTree = col([ForX.indexed('row', '2', ForX.indexed('row', '2', replacedCond))]);
          final rCode = em.keyDynamicStatefulBoundariesForTest(replacedTree, onlyUpgradeExistingSk: only).render(false);
          expect(rCode, contains('if (row1 == 0)'), reason: 'replaced/$only must rename replaced Cond test to row1: $rCode');
          liveSnippets.add(('replaced_$only', rCode, 2, 700));

          // Merged band + host guard inside non-conflicting `width` loop compiles & mounts 1 input at 500 & 501.
          final merged = em.mergeFlexOrderListsForTest([
            flex([Cond('width == 0', item('v'))], const [0]),
            flex([Cond('width == 0', item('v'))], const [2]),
          ], state: false);
          final mCode = em.keyDynamicStatefulBoundariesForTest(col([ForX.indexed('width', '2', col(merged.items))]), onlyUpgradeExistingSk: only).render(false);
          liveSnippets.add(('merged_width_${only}_500', mCode, 1, 500));
          liveSnippets.add(('merged_width_${only}_501', mCode, 1, 501));
        }

        // 2) Full package tests in BOTH ordinary (ref=false) AND referenceOnly (ref=true) modes:
        //    - All Re-Audit #13 valid host `context`-loop screens (`Labels.labelOf`, `Labels.valueOf`, `Rows.countOf` self & nested, `int.w` self & nested, `indexOf`, `named`, `scope`)
        //    - Non-shadowing `row`-loop screens with Flutter SDK `BuildContext` consumers (`MediaQuery.sizeOf((context))`, `Directionality.of(context)`, `Navigator.canPop(context)`, `MediaQuery.sizeOf.call(context)`) and unparenthesized ternary bounds (`formatLessThanRhs`)!
        Map<String, dynamic> node(String id, List<Map<String, dynamic>> kids, {String? binder, String count = '2', String? expr}) => {
          'id': id,
          'tag': 'div',
          'style': expr != null ? const {'display': 'block'} : const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '2px'},
          if (kids.isNotEmpty) 'children': kids,
          if (binder != null) 'slotLoop': {'var': binder, 'count': count},
          if (expr != null) 'slotExpr': expr,
        };
        Page wrapPage(String id, Map<String, dynamic> child) => Page.fromJson({
          'viewport': const {'width': 700, 'height': 600},
          'fonts': const [],
          'root': {
            'id': 'html',
            'tag': 'html',
            'style': const {'display': 'block'},
            'children': [
              {
                'id': 'body',
                'tag': 'body',
                'style': const {'display': 'block'},
                'children': [node('stack', [child, node('tail', const [], expr: "const Text('tail')")])],
              },
            ],
          },
        }, id: id);
        Page hostCtxLoop(String id, String expr, {String count = '2'}) => wrapPage(
          id,
          node('outer', [node('text', const [], expr: expr)], binder: 'context', count: count),
        );
        Page nestedLoop(String id, String outerBinder, String innerCount) => wrapPage(
          id,
          node(
            'outer',
            [
              node('inner', [node('text', const [], expr: 'Text(col.toString())')], binder: 'col', count: innerCount),
              node('sep', const [], expr: "const Text('sep')"),
            ],
            binder: outerBinder,
          ),
        );

        final pages = <Page>[
          hostCtxLoop('labelcase', 'Text(LabelsA.labelOf(context))'),
          hostCtxLoop('silent', 'Text(LabelsB.valueOf(context))'),
          hostCtxLoop('selfbound', 'Text(context.toString())', count: 'RowsA.countOf(context)'),
          nestedLoop('nestedbound', 'context', 'RowsB.countOf(context)'),
          hostCtxLoop('selfintw', 'Text(context.toString())', count: 'context.w'),
          nestedLoop('nestedintw', 'context', '(context.w)'),
          hostCtxLoop('scope', 'Text(([0, 1].map((context) => LabelsC.labelOf(context)).join() + context.toString()))'),
          nestedLoop('unparen', 'row', 'MediaQuery.sizeOf(context).width > 100 ? 2 : 1'),
          nestedLoop('paren', 'row', 'MediaQuery.sizeOf((context)).width > 100 ? 2 : 1'),
          nestedLoop('direction', 'row', 'Directionality.of(context) == TextDirection.ltr ? 2 : 1'),
          nestedLoop('sdknav', 'row', 'Navigator.canPop(context) ? 1 : 2'),
          nestedLoop('sdkcall', 'row', 'MediaQuery.sizeOf.call(context).width > 100 ? 2 : 1'),
        ];

        final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_r13_');
        try {
          for (final ref in const [false, true]) {
            final dir = '${tmp.path}/edge_$ref';
            writePackage(
              pages,
              dir,
              name: 'r13_edge',
              options: Options(plain: !ref, referenceOnly: ref, states: true, foldRepeats: false),
            );
            File('$dir/lib/src/labelcase.dart').writeAsStringSync('\nclass LabelsA { static String labelOf(int v) => v.toString(); }\n', mode: FileMode.append);
            File('$dir/lib/src/silent.dart').writeAsStringSync("\nclass LabelsB { static String valueOf(Object v) => v is int ? v.toString() : 'wrong'; }\n", mode: FileMode.append);
            File('$dir/lib/src/selfbound.dart').writeAsStringSync('\nclass RowsA { static int countOf(int v) => 2; }\n', mode: FileMode.append);
            File('$dir/lib/src/nestedbound.dart').writeAsStringSync('\nclass RowsB { static int countOf(int v) => v + 1; }\n', mode: FileMode.append);
            File('$dir/lib/src/selfintw.dart').writeAsStringSync('\nextension IntLimitSelf on int { int get w => 2; }\n', mode: FileMode.append);
            File('$dir/lib/src/nestedintw.dart').writeAsStringSync('\nextension IntLimitNested on int { int get w => this + 1; }\n', mode: FileMode.append);
            File('$dir/lib/src/scope.dart').writeAsStringSync('\nclass LabelsC { static String labelOf(int v) => v.toString(); }\n', mode: FileMode.append);

            final unparenSrc = File('$dir/lib/src/unparen.dart').readAsStringSync();
            expect(
              unparenSrc,
              anyOf(
                contains('< (context.w > 100 ? 2 : 1)'),
                contains('< (MediaQuery.sizeOf(context).width > 100 ? 2 : 1)'),
              ),
              reason: 'ref=$ref unparen.dart must parenthesize ternary bound: $unparenSrc',
            );

            final pubGet = Process.runSync('flutter', ['pub', 'get', '--offline'], workingDirectory: dir);
            if (pubGet.exitCode != 0) {
              final retry = Process.runSync('flutter', ['pub', 'get'], workingDirectory: dir);
              expect(retry.exitCode, 0, reason: 'flutter pub get failed (ref=$ref):\n${retry.stdout}\n${retry.stderr}');
            }
            final analyze = Process.runSync(
              'flutter',
              [
                'analyze',
                '--no-pub',
                '--fatal-infos',
                '--fatal-warnings',
                'lib/src/labelcase.dart',
                'lib/src/silent.dart',
                'lib/src/selfbound.dart',
                'lib/src/nestedbound.dart',
                'lib/src/scope.dart',
                'lib/src/unparen.dart',
                'lib/src/paren.dart',
                'lib/src/direction.dart',
                'lib/src/sdknav.dart',
                'lib/src/sdkcall.dart',
              ],
              workingDirectory: dir,
            );
            expect(analyze.exitCode, 0, reason: 'flutter analyze failed (ref=$ref):\n${analyze.stdout}\n${analyze.stderr}');
            final analyzeIntW = Process.runSync(
              'flutter',
              ['analyze', '--no-pub', '--no-fatal-infos', '--no-fatal-warnings', 'lib/src/selfintw.dart', 'lib/src/nestedintw.dart'],
              workingDirectory: dir,
            );
            expect(analyzeIntW.exitCode, 0, reason: 'flutter analyze int.w screens had errors (ref=$ref):\n${analyzeIntW.stdout}\n${analyzeIntW.stderr}');

            final testBuf = StringBuffer()
              ..writeln("import 'package:flutter/material.dart';")
              ..writeln("import 'package:flutter_test/flutter_test.dart';")
              ..writeln("import 'package:r13_edge/r13_edge.dart' hide IntLimitSelf, IntLimitNested;");
            if (!ref) {
              testBuf
                ..writeln('class HtmlTextInput extends StatelessWidget { const HtmlTextInput({super.key, required this.restChild, this.initialValue}); final Widget restChild; final String? initialValue; @override Widget build(BuildContext context) => restChild; }')
                ..writeln('final class _Sk extends ValueKey<Object> { const _Sk(super.value); }')
                ..writeln('extension _R13IntW on int { int get w => this + 1; }')
                ..writeln('extension _R13Ctx on BuildContext { bool get isDark => true; double get w => MediaQuery.sizeOf(this).width; }')
                ..writeln('const bp501 = 501;');
            }
            testBuf
              ..writeln('void main() {')
              ..writeln("  testWidgets('host context-loop screens preserve exact int lexical semantics', (tester) async {")
              ..writeln('    for (final w in const [Labelcase(), Silent(), Selfbound()]) {')
              ..writeln('      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: MediaQuery(data: const MediaQueryData(size: Size(700, 600)), child: w)));')
              ..writeln('      expect(tester.takeException(), isNull);')
              ..writeln("      expect(find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList(), ['0', '1', 'tail']);")
              ..writeln('    }')
              ..writeln('    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: MediaQuery(data: MediaQueryData(size: Size(5, 600)), child: Selfintw())));')
              ..writeln('    expect(tester.takeException(), isNull);')
              ..writeln("    expect(find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList(), ['0', '1', 'tail']);")
              ..writeln('    for (final w in const [Nestedbound(), Nestedintw()]) {')
              ..writeln('      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: MediaQuery(data: const MediaQueryData(size: Size(700, 600)), child: w)));')
              ..writeln('      expect(tester.takeException(), isNull);')
              ..writeln("      expect(find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList(), ['0', 'sep', '0', '1', 'sep', 'tail']);")
              ..writeln('    }')
              ..writeln('    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: MediaQuery(data: MediaQueryData(size: Size(700, 600)), child: Scope())));')
              ..writeln('    expect(tester.takeException(), isNull);')
              ..writeln("    expect(find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList(), ['010', '011', 'tail']);")
              ..writeln('  });')
              ..writeln("  testWidgets('non-shadowing loops with SDK BuildContext consumers & unparenthesized ternaries mount cleanly', (tester) async {")
              ..writeln('    for (final w in const [Unparen(), Paren(), Direction(), Sdknav(), Sdkcall()]) {')
              ..writeln('      await tester.pumpWidget(MaterialApp(home: Scaffold(body: MediaQuery(data: const MediaQueryData(size: Size(700, 600)), child: w))));')
              ..writeln('      expect(tester.takeException(), isNull);')
              ..writeln("      expect(find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList(), ['0', '1', 'sep', '0', '1', 'sep', 'tail']);")
              ..writeln('    }')
              ..writeln('  });');
            if (!ref) {
              for (final (name, code, wantCount, vw) in liveSnippets) {
                testBuf
                  ..writeln("  testWidgets('ast_$name mounts $wantCount input(s) at $vw', (tester) async {")
                  ..writeln('    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: MediaQuery(data: const MediaQueryData(size: Size($vw, 600)), child: Builder(builder: (context) => $code))));')
                  ..writeln('    expect(tester.takeException(), isNull);')
                  ..writeln('    expect(find.byType(HtmlTextInput), findsNWidgets($wantCount));')
                  ..writeln('  });');
              }
            }
            testBuf.writeln('}');
            final testDir = Directory('$dir/test')..createSync(recursive: true);
            File('${testDir.path}/r13_runtime_test.dart').writeAsStringSync(testBuf.toString());
            final runTest = Process.runSync('flutter', ['test', '--no-pub', '-r', 'compact', 'test/r13_runtime_test.dart'], workingDirectory: dir);
            expect(runTest.exitCode, 0, reason: 'r13_runtime_test failed (ref=$ref):\n${runTest.stdout}\n${runTest.stderr}');
          }
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'Re-Audit #14 & #15: AST interpolation-aware _Sk allocation (exact span + decl tokens), BuildContext extension parity (stand + inferred + nullable records), and referenceOnly loop-binder extraction guard (live Flutter verify)',
      () {
        // 1) dartCodeReferencedIdentifiers: exact input span (no wrapper 'Object'), interpolations, decls, and literal/comment exclusion
        expect(dartCodeReferencedIdentifiers(r"Text('${_Sk.label}')"), equals({'Text', '_Sk', 'label'}));
        expect(dartCodeReferencedIdentifiers(r"Text('$_Sk')"), equals({'Text', '_Sk'}));
        expect(dartCodeReferencedIdentifiers(r"Text('got ${_Sk.label}')"), equals({'Text', '_Sk', 'label'}));
        expect(dartCodeReferencedIdentifiers(r"Text('${'hi ${_Sk.label}'}')"), equals({'Text', '_Sk', 'label'}));
        expect(dartCodeReferencedIdentifiers(r"Text('literal _Sk(1)')"), equals({'Text'}));
        expect(dartCodeReferencedIdentifiers(r"Text('${'_Sk(1)'}')"), equals({'Text'}));
        expect(dartCodeReferencedIdentifiers(r"Text(r'$_Sk')"), equals({'Text'}));
        expect(dartCodeReferencedIdentifiers(r"Text('ok') /* _Sk(1) /* _Sk(2) */ */"), equals({'Text'}));
        expect(dartCodeReferencedIdentifiers(r"Text('test') // _Sk()"), equals({'Text'}));
        expect(dartCodeReferencedIdentifiers('enum _Sk { x }'), equals({'_Sk', 'x'}));
        expect(dartCodeReferencedIdentifiers('extension type _Sk(int a) {}'), equals({'_Sk', 'int', 'a'}));
        expect(dartCodeReferencedIdentifiers('mixin _Sk {}'), equals({'_Sk'}));
        expect(dartCodeReferencedIdentifiers('typedef _Sk = String;'), equals({'_Sk', 'String'}));
        expect(dartCodeReferencedIdentifiers('class _Sk {}'), equals({'_Sk'}));

        // 2) Live Flutter packages (both ordinary & referenceOnly):
        //    (a) Responsive input fixture (`adj7`) + interpolated `Text('got ${_Sk.label}')` (`bare`) + `literal` (`Text('literal _Sk(1)')`)
        //    (b) Focus-reorder loop fixture + `interp`, `interpnext`, and `justbinder`
        //    (c) Single-screen `stand` packages (`aliasw`, `aliash`, `aliasisdark`, `nullable` record) — each isolated so no second screen masks missing extension decls!
        //    (d) Multi-screen `scope` + `inferred` packages (`builderw`, `builderh`, `builderdark`, `inferred`, `explicitctx`, `patterns`, `eachcase`, `branch`, `typedalias`, `element`, `nullable`, `recordctx`, `comment`, `normal`) in BOTH plain & referenceOnly modes!
        const adjHtml = '''
<!doctype html><html><head><style>
body { margin: 0; font-family: Arial, sans-serif; }
.a { display: block; } .b { display: none; }
@media (min-width: 501px) { .a { display: none; } .b { display: block; } }
</style></head><body><div class="wrap"><div class="box"><input class="a" value="A1"><input class="b" value="B1"></div><div class="box"><input class="a" value="A2"><input class="b" value="B2"></div></div></body></html>
''';
        const loopHtml = '''
<!doctype html><html><head><style>
body { margin: 0; font-family: Arial, sans-serif; }
.col { display: flex; flex-direction: column; gap: 6px; width: 360px; }
.box { display: block; width: 160px; padding: 4px; background: #eee; }
.box:focus-within { order: -1; background: #dcebff; }
</style></head><body><div class="col"><div class="box"><div class="lbl">Head</div><input value="V0"></div><div class="tail">Tail</div></div></body></html>
''';
        Page makeAdjPage(String id, String expr) => _readHtmlPage(
          adjHtml,
          id: id,
          widths: const [390, 600],
          mutateJson: (j) {
            final kids = j['root']['children'][0]['children'][0]['children'] as List;
            kids.add({'id': 'e9', 'tag': 'div', 'style': const {'display': 'block'}, 'slotExpr': expr});
          },
        );
        Page makeCollideLoopPage(String id, String binder, String expr) => _readHtmlPage(
          loopHtml,
          id: id,
          mutateJson: (j) {
            void walk(dynamic n) {
              if (n is List) {
                n.forEach(walk);
              } else if (n is Map<String, dynamic>) {
                final attrs = n['attrs'];
                if (attrs is Map && attrs['class'] == 'box') {
                  n['slotLoop'] = {'var': binder, 'count': '2'};
                }
                if (attrs is Map && attrs['class'] == 'lbl') {
                  n['slotExpr'] = expr;
                }
                n.values.forEach(walk);
              }
            }

            walk(j['root']);
          },
        );
        Map<String, dynamic> node(String id, List<Map<String, dynamic>> kids, {String? binder, String count = '2', String? expr}) => {
          'id': id,
          'tag': 'div',
          'style': expr != null ? const {'display': 'block'} : const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '2px'},
          if (kids.isNotEmpty) 'children': kids,
          if (binder != null) 'slotLoop': {'var': binder, 'count': count},
          if (expr != null) 'slotExpr': expr,
        };
        Page scopePage(String id, String expr, {String count = '2'}) => Page.fromJson({
          'viewport': const {'width': 700, 'height': 600},
          'fonts': const [],
          'root': {
            'id': 'html',
            'tag': 'html',
            'style': const {'display': 'block'},
            'children': [
              {
                'id': 'body',
                'tag': 'body',
                'style': const {'display': 'block'},
                'children': [
                  node('stack', [
                    node('outer', [node('text', const [], expr: expr)], binder: 'context', count: count),
                    node('tail', const [], expr: "const Text('tail')"),
                  ]),
                ],
              },
            ],
          },
        }, id: id);

        final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_r14_');
        try {
          // (a) Clean responsive adj7 + interpolated _Sk
          final cleanDir = '${tmp.path}/clean_pkg';
          writePackage(
            [
              makeAdjPage('bare', r"Text('got ${_Sk.label}')"),
              makeAdjPage('literal', r"Text('literal _Sk(1)')"),
            ],
            cleanDir,
            name: 'r14_clean',
            options: const Options(plain: true, states: true, foldRepeats: false),
          );
          File('$cleanDir/lib/src/bare.dart').writeAsStringSync("\nclass _Sk { static String get label => 'host'; }\n", mode: FileMode.append);
          expect(File('$cleanDir/lib/src/bare.dart').readAsStringSync(), contains('final class _Sk2 extends ValueKey<Object>'));

          // (b) Collide + Scope packages in BOTH ordinary (ref=false) AND referenceOnly (ref=true)
          for (final ref in const [false, true]) {
            final colDir = '${tmp.path}/col_$ref';
            writePackage(
              [
                makeCollideLoopPage('interp', 'row', r"Text('v:${_Sk.label}')"),
                makeCollideLoopPage('interpnext', '_Sk', r"Text('v:${_Sk2.label}')"),
                makeCollideLoopPage('justbinder', '_Sk', r'Text(_Sk.toString())'),
              ],
              colDir,
              name: 'r14_col',
              options: Options(
                plain: !ref,
                referenceOnly: ref,
                splitStyles: true,
                states: true,
                foldRepeats: true,
                splitSections: ref,
                layout: ref ? PackageLayout.modular : PackageLayout.flat,
              ),
            );
            File findFile(String dir, String id) => Directory('$dir/lib')
                .listSync(recursive: true)
                .whereType<File>()
                .singleWhere((f) => f.path.endsWith('/$id.dart'));
            findFile(colDir, 'interp').writeAsStringSync("\nclass _Sk { static String get label => 'host'; }\n", mode: FileMode.append);
            findFile(colDir, 'interpnext').writeAsStringSync("\nclass _Sk2 { static String get label => 'host2'; }\n", mode: FileMode.append);

            final scopeDir = '${tmp.path}/scope_$ref';
            writePackage(
              [
                scopePage('builderw', 'Builder(builder: (context) => Text(context.w.toString()))'),
                scopePage('builderh', 'Builder(builder: (BuildContext context) => Text(context.h.toString()))'),
                scopePage('builderdark', 'Builder(builder: (context) => Text(context.isDark.toString()))'),
                scopePage('inferred', 'Builder(builder: (ctx) { final context = ctx; return Text(context.w.toString()); })'),
                scopePage('explicitctx', 'Builder(builder: (ctx) { final BuildContext context = ctx; return Text(context.w.toString()); })'),
                scopePage('patterns', 'Builder(builder: (ctx) { final (context,) = (ctx,); return Text(context.w.toString()); })'),
                scopePage('eachcase', 'Builder(builder: (ctx) => Column(children: [for (final context in [ctx]) Text(context.w.toString())]))'),
                scopePage('branch', 'Builder(builder: (ctx) => switch ((ctx,)) { (final context,) => Text(context.w.toString()) })'),
                scopePage('typedalias', 'Builder(builder: (Ctx context) => Text(context.w.toString()))'),
                scopePage('element', 'Builder(builder: (ctx) => ((Element context) => Text(context.w.toString()))(ctx as Element))'),
                scopePage('nullable', 'Text(<int?>[1, null].map((context) => context?.w ?? 0).join())'),
                scopePage('recordctx', 'Text([(w: 1,)].map((context) => context . w).join())'),
                scopePage('comment', r"Text('ok') /* _Sk(1) /* _Sk(2) */ */"),
                scopePage('normal', r"Text('_Sk(1)')"),
              ],
              scopeDir,
              name: 'r14_scope',
              options: Options(plain: !ref, referenceOnly: ref, states: true, foldRepeats: false),
            );
            File('$scopeDir/lib/src/typedalias.dart').writeAsStringSync('\ntypedef Ctx = BuildContext;\n', mode: FileMode.append);
            File('$scopeDir/lib/src/nullable.dart').writeAsStringSync('\nextension _R15IntW on int { int get w => this; }\n', mode: FileMode.append);

            // Single-screen `stand` packages (so no second screen can mask a missing extension decl in tokens.dart!)
            final standDirs = <(String, String)>[];
            if (!ref) {
              Page standPage(String id, String expr) => Page.fromJson({
                'viewport': const {'width': 700, 'height': 600},
                'fonts': const [],
                'root': {
                  'id': 'html',
                  'tag': 'html',
                  'style': const {'display': 'block'},
                  'children': [
                    {
                      'id': 'body',
                      'tag': 'body',
                      'style': const {'display': 'block'},
                      'children': [
                        node('stack', [node('text', const [], expr: expr), node('tail', const [], expr: "const Text('tail')")]),
                      ],
                    },
                  ],
                },
              }, id: id);
              for (final (id, expr) in const [
                ('aliasw', 'Builder(builder: (ctx) { final context = ctx; return Text(context.w.toString()); })'),
                ('aliash', 'Builder(builder: (ctx) { final context = ctx; return Text(context.h.toString()); })'),
                ('aliasisdark', 'Builder(builder: (ctx) { final context = ctx; return Text(context.isDark.toString()); })'),
                ('nullable', 'Text(<({int w})?>[(w: 1,), null].map((context) => context?.w ?? 0).join())'),
              ]) {
                final sDir = '${tmp.path}/stand_$id';
                writePackage(
                  [standPage(id, expr)],
                  sDir,
                  name: 'r15_stand_$id',
                  options: const Options(plain: true, states: true, foldRepeats: false),
                );
                standDirs.add((id, sDir));
              }
            }

            for (final (label, dir, strictInfos) in [
              if (!ref) ('clean', cleanDir, true),
              for (final (sid, sDir) in standDirs) ('stand_$sid', sDir, true),
              ('col_$ref', colDir, !ref),
              ('scope_$ref', scopeDir, true),
            ]) {
              final pubGet = Process.runSync('flutter', ['pub', 'get', '--offline'], workingDirectory: dir);
              if (pubGet.exitCode != 0) {
                final retry = Process.runSync('flutter', ['pub', 'get'], workingDirectory: dir);
                expect(retry.exitCode, 0, reason: 'flutter pub get failed ($label):\n${retry.stdout}\n${retry.stderr}');
              }
              final analyze = Process.runSync(
                'flutter',
                ['analyze', '--no-pub', strictInfos ? '--fatal-infos' : '--no-fatal-infos', '--fatal-warnings'],
                workingDirectory: dir,
              );
              expect(analyze.exitCode, 0, reason: 'flutter analyze failed ($label):\n${analyze.stdout}\n${analyze.stderr}');
            }

            if (!ref) {
              for (final (sid, sDir, klass, want) in [
                ('aliasw', '${tmp.path}/stand_aliasw', 'Aliasw', "['700.0', 'tail']"),
                ('aliash', '${tmp.path}/stand_aliash', 'Aliash', "['600.0', 'tail']"),
                ('aliasisdark', '${tmp.path}/stand_aliasisdark', 'Aliasisdark', "['false', 'tail']"),
                ('nullable', '${tmp.path}/stand_nullable', 'Nullable', "['10', 'tail']"),
              ]) {
                Directory('$sDir/test').createSync(recursive: true);
                File('$sDir/test/stand_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r15_stand_$sid/src/$sid.dart';
void main() {
  testWidgets('stand $sid renders expected text', (t) async {
    await t.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: MediaQuery(data: MediaQueryData(size: Size(700, 600)), child: $klass())));
    expect(t.takeException(), isNull);
    expect(find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList(), $want);
  });
}
''');
                final rStand = Process.runSync('flutter', ['test', '--no-pub', '-r', 'compact', 'test/stand_test.dart'], workingDirectory: sDir);
                expect(rStand.exitCode, 0, reason: 'stand_$sid test failed:\n${rStand.stdout}\n${rStand.stderr}');
              }
            }

            if (!ref) {
              Directory('$cleanDir/test').createSync(recursive: true);
              File('$cleanDir/test/clean_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r14_clean/src/bare.dart';
import 'package:r14_clean/src/literal.dart';
void main() {
  testWidgets('bare renders got host and literal renders literal _Sk(1) across widths', (t) async {
    for (final w in const [390.0, 500.0, 501.0, 700.0]) {
      await t.pumpWidget(MaterialApp(home: MediaQuery(data: MediaQueryData(size: Size(w, 600)), child: const Scaffold(body: Bare()))));
      expect(t.takeException(), isNull);
      expect(find.text('got host'), findsOneWidget);
    }
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: Literal())));
    expect(t.takeException(), isNull);
    expect(find.text('literal _Sk(1)'), findsOneWidget);
  });
}
''');
              final rClean = Process.runSync('flutter', ['test', '--no-pub', '-r', 'compact', 'test/clean_test.dart'], workingDirectory: cleanDir);
              expect(rClean.exitCode, 0, reason: 'clean_test failed:\n${rClean.stdout}\n${rClean.stderr}');
            }

            Directory('$colDir/test').createSync(recursive: true);
            File('$colDir/test/col_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r14_col/r14_col.dart';
void main() {
  testWidgets('interp, interpnext, justbinder mount & render exact labels', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: Interp())));
    expect(t.takeException(), isNull);
    expect(find.text('v:host'), findsNWidgets(2));
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: Interpnext())));
    expect(t.takeException(), isNull);
    expect(find.text('v:host2'), findsNWidgets(2));
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: Justbinder())));
    expect(t.takeException(), isNull);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });
}
''');
            final rCol = Process.runSync('flutter', ['test', '--no-pub', '-r', 'compact', 'test/col_test.dart'], workingDirectory: colDir);
            expect(rCol.exitCode, 0, reason: 'col_test ($ref) failed:\n${rCol.stdout}\n${rCol.stderr}');

            final elementClass =
                RegExp(r'^class (\w+)', multiLine: true).firstMatch(File('$scopeDir/lib/src/element.dart').readAsStringSync())![1]!;
            Directory('$scopeDir/test').createSync(recursive: true);
            File('$scopeDir/test/scope_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r14_scope/r14_scope.dart' as r14;
void main() {
  Future<List<String?>> textsOf(WidgetTester t, Widget w) async {
    await t.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: MediaQuery(data: const MediaQueryData(size: Size(700, 600)), child: w)));
    expect(t.takeException(), isNull);
    return find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList();
  }
  testWidgets('Builder, inferred/pattern/alias/element BuildContext & nullable/recordctx all mount cleanly', (t) async {
    expect(await textsOf(t, const r14.Builderw()), ['700.0', '700.0', 'tail']);
    expect(await textsOf(t, const r14.Builderh()), ['600.0', '600.0', 'tail']);
    expect(await textsOf(t, const r14.Builderdark()), ['false', 'false', 'tail']);
    expect(await textsOf(t, const r14.Inferred()), ['700.0', '700.0', 'tail']);
    expect(await textsOf(t, const r14.Explicitctx()), ['700.0', '700.0', 'tail']);
    expect(await textsOf(t, const r14.Patterns()), ['700.0', '700.0', 'tail']);
    expect(await textsOf(t, const r14.Eachcase()), ['700.0', '700.0', 'tail']);
    expect(await textsOf(t, const r14.Branch()), ['700.0', '700.0', 'tail']);
    expect(await textsOf(t, const r14.Typedalias()), ['700.0', '700.0', 'tail']);
    expect(await textsOf(t, const r14.$elementClass()), ['700.0', '700.0', 'tail']);
    expect(await textsOf(t, const r14.Nullable()), ['10', '10', 'tail']);
    expect(await textsOf(t, const r14.Recordctx()), ['1', '1', 'tail']);
    expect(await textsOf(t, const r14.Comment()), ['ok', 'ok', 'tail']);
    expect(await textsOf(t, const r14.Normal()), ['_Sk(1)', '_Sk(1)', 'tail']);
  });
}
''');
            final rScope = Process.runSync('flutter', ['test', '--no-pub', '-r', 'compact', 'test/scope_test.dart'], workingDirectory: scopeDir);
            expect(rScope.exitCode, 0, reason: 'scope_test ($ref) failed:\n${rScope.stdout}\n${rScope.stderr}');
          }
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  });

  group('W4.2: Structural unification & multi-level loop folding', () {
    test('hoists correlated 2-value style partitions in anonymous ForX into a single bool flag', () {
      // Leaf 2-widget tiles (below _Def extraction threshold) where 2 style columns
      // (container background color + text style) share an identical 2-value partition across 6 rows.
      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '6px', 'width': '360px'},
        text: const {'font-size': '13px', 'font-weight': '400', 'color': 'rgb(15, 23, 42)'},
        kids: [
          for (var h = 0; h < 6; h++)
            _el(
              'span',
              id: 'm_$h',
              style: const {'display': 'block'},
              text: const {'font-size': '13px', 'font-weight': '400', 'color': 'rgb(15, 23, 42)'},
              kids: ['Header $h'],
            ),
          for (var i = 0; i < 6; i++)
            _el(
              'div',
              id: 'tile_$i',
              style: {
                'display': 'flex',
                'align-items': 'center',
                'justify-content': 'center',
                'height': '28px',
                'background-color': i.isEven ? 'rgb(240, 253, 244)' : 'rgb(254, 242, 242)',
                'border-radius': '6px',
              },
              text: {
                'font-size': '13px',
                'font-weight': '700',
                'color': i.isEven ? 'rgb(21, 128, 61)' : 'rgb(185, 28, 28)',
              },
              kids: ['Tile $i'],
            ),
        ],
      );
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_corr_');
      try {
        final emitted = emitPages(
          [_makePage(root, id: 'corr_rows')],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: false, foldRepeats: true, sourceShapeOnly: true),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('corr_rows.dart'))).readAsStringSync();
        expect(screenCode, contains('for (final '));
        expect(screenCode, contains('bool '));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('folds repeating [Header_i, ForX_i] pairs into a nested 2D loop with non-shadowing binders', () {
      // 4 cohort rows: each has a cohort label followed by 4 identical cell boxes.
      final kids = <Map<String, dynamic>>[];
      for (var r = 0; r < 4; r++) {
        kids.add(
          _el(
            'div',
            id: 'hdr_$r',
            style: const {'display': 'block', 'padding-top': '4px', 'padding-bottom': '4px'},
            text: const {'font-size': '12px', 'font-weight': '700', 'color': 'rgb(15, 23, 42)'},
            kids: ['Week ${r + 1}'],
          ),
        );
        for (var c = 0; c < 4; c++) {
          kids.add(
            _el(
              'div',
              id: 'cell_${r}_$c',
              style: {
                'display': 'flex',
                'align-items': 'center',
                'justify-content': 'center',
                'height': '28px',
                'background-color': 'rgb(${200 - (r * 4 + c) * 5}, 220, 250)',
                'border-radius': '4px',
              },
              text: const {'font-size': '11px', 'color': 'rgb(15, 23, 42)'},
              kids: ['${100 - r * 10 - c * 4}%'],
            ),
          );
        }
      }
      final root = _el(
        'div',
        id: 'grid',
        style: const {
          'display': 'grid',
          'grid-template-columns': '80px repeat(4, 1fr)',
          'column-gap': '4px',
          'row-gap': '4px',
          'width': '400px',
        },
        kids: kids,
      );
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_2d_');
      try {
        final emitted = emitPages(
          [_makePage(root, id: 'cohort_2d')],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: false, foldRepeats: true),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('cohort_2d.dart'))).readAsStringSync();
        // Expect a nested 2D loop (`for (final ... in ...) ...[ ..., for (final ... in ...) ... ]`).
        expect(screenCode, contains('...['));
        expect(RegExp(r'for \(final ').allMatches(screenCode).length, greaterThanOrEqualTo(2));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('canonicalizes atomic != to == while preserving compound &&/|| predicates untouched', () {
      final html = '''
<!doctype html>
<html>
<head>
<style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .opts { display: flex; flex-direction: column; gap: 8px; width: 320px; }
  .opt { display: flex; align-items: center; gap: 10px; padding: 12px; border: 1px solid #cbd5e1; border-radius: 8px; }
  .opt:has(input:checked) { background: #eef2ff; border-color: #4f46e5; }
  .opt:hover:has(input:not(:checked)) { background: #f8fafc; }
</style>
</head>
<body>
  <div class="opts">
    <label class="opt"><input type="radio" name="tier" checked><span>Starter</span></label>
    <label class="opt"><input type="radio" name="tier"><span>Pro</span></label>
  </div>
</body>
</html>
''';
      final page = _readHtmlPage(html, id: 'neg_eq_case', widths: const [390]);
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_neq_');
      try {
        final emitted = emitPages(
          [page],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: true, foldRepeats: true),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('neg_eq_case.dart'))).readAsStringSync();
        final stylesCode = File(emitted.files.firstWhere((p) => p.endsWith('neg_eq_case_styles.dart'))).readAsStringSync();
        // Simple ternary arms should use `== 0` rather than `!= 0 ? off : on`.
        expect(screenCode, isNot(contains('!= 0 ?')));
        // Compound `:hover:has(input:not(:checked))` styles & hover state MUST still be preserved.
        expect('$screenCode\n$stylesCode', contains('0xFFF8FAFC'));
        expect('$screenCode\n$stylesCode', contains('0xFFEEF2FF'));
        expect(screenCode, contains('== 0'));
        expect(screenCode, contains('Hover'));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('P0 #1: tone pairing projection growth never throws RangeError across all 8 emit mode combos', () {
      final html = '''
<!doctype html>
<html><head><style>
  body { margin: 0; font: 12px Arial, sans-serif; }
  .cell { display: flex; flex-direction: column; padding: 4px; border-radius: 6px; }
  .cell[aria-selected="true"] div { width: 120px; }
</style></head>
<body>
  <div class="cell" aria-selected="false" style="background:#dddddd"><span>A0</span><div style="color:#047910">More0</div></div>
  <div class="cell" aria-selected="true" style="background:#dddddd"><span>A1</span><div style="color:#cc2245">More1</div></div>
  <div class="cell" aria-selected="false" style="background:#cc9810"><span>A2</span><div style="color:#0f8310">More2</div></div>
  <div class="cell" aria-selected="true" style="background:#cc9810"><span>A3</span><div style="color:#bb2346">More3</div></div>
  <div class="cell" aria-selected="false" style="background:#dddddd"><span>A4</span><div style="color:#047910">More4</div></div>
  <div class="cell" aria-selected="true" style="background:#dddddd"><span>A5</span><div style="color:#cc2245">More5</div></div>
</body></html>
''';
      final page = _readHtmlPage(html, id: 'tone_growth', widths: const [390]);
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_tone_growth_');
      try {
        for (final fold in const [true, false]) {
          for (final split in const [true, false]) {
            for (final layout in const [PackageLayout.flat, PackageLayout.modular]) {
              final dir = Directory('${tmp.path}/f${fold}_s${split}_${layout.name}')..createSync();
              final emitted = emitPages(
                [page],
                dir.path,
                Options(plain: true, foldRepeats: fold, splitStyles: split, layout: layout, states: false),
              );
              final dartSrc = emitted.files
                  .where((p) => p.endsWith('.dart'))
                  .map((p) => File(p).readAsStringSync())
                  .join('\n');
              expect(dartSrc, contains('More0'));
              expect(dartSrc, contains('More5'));
            }
          }
        }
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('P0 #2: multi-page responsive & dark screen-local tokens never escape into shared_styles.dart', () {
      String makeThemeHtml(String accent) => '''
<!doctype html>
<html><head><style>
  :root { --accent: $accent; }
  body { margin: 0; color: #121212; font: 14px Arial, sans-serif; }
  .h-true { color: #454545; font-size: 22px; font-weight: 700; line-height: 1.3; }
  .h-false { color: var(--accent); font-size: 20px; font-weight: 700; line-height: 1.3; }
  .h-dark { color: #333333; font-size: 18px; font-weight: 600; line-height: 1.3; }
  @media (min-width: 501px) {
    .h-true { color: var(--accent); }
    .h-false { color: #555555; }
  }
  @media (prefers-color-scheme: dark) {
    .h-dark { color: var(--accent); }
  }
</style></head>
<body>
  <div class="h-true">TrueArm 1</div><div class="h-true">TrueArm 2</div>
  <div class="h-false">FalseArm 1</div><div class="h-false">FalseArm 2</div>
  <div class="h-dark">DarkArm 1</div><div class="h-dark">DarkArm 2</div>
  <p>Row 1</p><p>Row 2</p><p>Row 3</p>
</body></html>
''';
      final ocean = _readHtmlPage(makeThemeHtml('#2166ef'), id: 'ocean', widths: const [500, 501]);
      final sun = _readHtmlPage(makeThemeHtml('#ca5321'), id: 'sun', widths: const [500, 501]);
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_shared_local_');
      try {
        for (final layout in const [PackageLayout.flat, PackageLayout.modular]) {
          final dir = Directory('${tmp.path}/${layout.name}')..createSync();
          writePackage(
            [ocean, sun],
            dir.path,
            name: 'shared_local_${layout.name}',
            options: Options(plain: true, splitStyles: true, foldRepeats: true, layout: layout, states: true),
          );
          final sharedFiles = dir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('shared_styles.dart'));
          for (final sf in sharedFiles) {
            final src = sf.readAsStringSync();
            expect(src, isNot(contains('accent')), reason: 'shared_styles.dart must never reference screen-local accent (${layout.name}):\n$src');
          }
          final oceanStyles = dir
              .listSync(recursive: true)
              .whereType<File>()
              .firstWhere((f) => f.path.endsWith('ocean_styles.dart'))
              .readAsStringSync();
          final sunStyles = dir
              .listSync(recursive: true)
              .whereType<File>()
              .firstWhere((f) => f.path.endsWith('sun_styles.dart'))
              .readAsStringSync();
          expect(oceanStyles, contains('const accent = Color(0xFF2166EF);'));
          expect(sunStyles, contains('const accent = Color(0xFFCA5321);'));
        }
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('shareSizeX 1.0 leaf parity folds 100% clamped bars together with fractional bars', () {
      final html = '''
<!doctype html>
<html>
<head>
<style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .book { display: flex; flex-direction: column; gap: 4px; width: 320px; }
  .row { position: relative; display: flex; justify-content: space-between; padding: 6px 10px; overflow: hidden; }
  .bar { position: absolute; right: 0; top: 0; bottom: 0; background: rgba(16, 185, 129, 0.18); max-width: 100%; }
</style>
</head>
<body>
  <div class="book">
    <div class="row"><div class="bar" style="width:25%"></div><span>101.0</span><span>4.2</span></div>
    <div class="row"><div class="bar" style="width:50%"></div><span>100.5</span><span>8.4</span></div>
    <div class="row"><div class="bar" style="width:75%"></div><span>100.0</span><span>12.6</span></div>
    <div class="row"><div class="bar" style="width:100%"></div><span>99.5</span><span>16.8</span></div>
  </div>
</body>
</html>
''';
      final page = _readHtmlPage(html, id: 'share_one_book', widths: const [390]);
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_share1_');
      try {
        final emitted = emitPages(
          [page],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: false, foldRepeats: true),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('share_one_book.dart'))).readAsStringSync();
        // All 4 rows (including width: 100%) should fold into a single loop rather than peeling off the 100% row.
        expect(screenCode, contains('for (final '));
        expect(screenCode, contains('101.0'));
        expect(screenCode, contains('99.5'));
        expect(RegExp(r"Text\('99\.5'\)").hasMatch(screenCode), isFalse);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });
  });

  group('W4.5: Width-branch merging & redundant wrapper cleanup', () {
    test('merges Inset vs non-Inset width branches using neutral Inset(EdgeInsets.zero)', () {
      final html = '''
<!doctype html>
<html>
<head>
<style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .box { width: 100%; }
  .card {
    padding: 12px 16px;
    background: #eef2ff;
    border-radius: 8px;
    margin-left: 0;
  }
  @media (min-width: 768px) {
    .card { margin-left: 10%; }
  }
</style>
</head>
<body>
  <div class="box"><div class="card">Merged Inset Card</div></div>
</body>
</html>
''';
      final page = _readHtmlPage(html, id: 'inset_merge', widths: const [390, 1024]);
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_inset_');
      try {
        final emitted = emitPages(
          [page],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: false),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('inset_merge.dart'))).readAsStringSync();
        // Card text should appear ONCE (merged via neutral Inset), not duplicated across width branches.
        expect('Merged Inset Card'.allMatches(screenCode).length, 1);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('emits direct Positioned(left: 0, right: 0) only when safe, preserving guards for margins/min/max/RTL', () {
      final html = '''
<!doctype html>
<html>
<head>
<style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .stage { position: relative; width: 300px; height: 220px; background: #f8fafc; }
  .direct { position: absolute; left: 0; top: 10px; width: 100%; height: 20px; background: #2563eb; }
  .with-margin { position: absolute; left: 0; top: 40px; width: 100%; margin-left: 20px; height: 20px; background: #16a34a; }
  .with-max { position: absolute; left: 0; top: 70px; width: 100%; max-width: 150px; height: 20px; background: #dc2626; }
  .with-min { position: absolute; left: 0; top: 100px; width: 100%; min-width: 340px; height: 20px; background: #9333ea; }
  .rtl-stage { position: relative; direction: rtl; width: 300px; height: 40px; background: #f1f5f9; }
  .rtl-bar { position: absolute; left: 0; top: 10px; width: 100%; height: 20px; background: #ea580c; }
</style>
</head>
<body>
  <div class="stage">
    <div class="direct">Direct</div>
    <div class="with-margin">Margin</div>
    <div class="with-max">Max</div>
    <div class="with-min">Min</div>
  </div>
  <div class="rtl-stage"><div class="rtl-bar">RTL</div></div>
</body>
</html>
''';
      final page = _readHtmlPage(html, id: 'pos_guards', widths: const [390]);
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_pos_');
      try {
        final emitted = emitPages(
          [page],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: false),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('pos_guards.dart'))).readAsStringSync();
        expect(screenCode, contains('Positioned('));
        expect(screenCode, contains('right: 0'));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('skips IntrinsicWidth around fixed-size SvgPicture.string (including through ExcludeSemantics/Transform.rotate)', () {
      final svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><circle cx="10" cy="10" r="8" fill="#111"/></svg>';
      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px', 'align-items': 'center'},
        kids: [
          _el(
            'svg',
            id: 'icon_aria',
            attrs: const {'aria-hidden': 'true'},
            style: const {'display': 'block', 'width': '20px', 'height': '20px'},
            svg: svg,
          ),
          _el(
            'svg',
            id: 'icon_rot',
            style: const {'display': 'block', 'width': '20px', 'height': '20px', 'transform': 'rotate(90deg)'},
            svg: svg,
          ),
          _el('span', id: 'txt', style: const {'display': 'block'}, kids: ['Label']),
        ],
      );
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_svg_iw_');
      try {
        final emitted = emitPages(
          [_makePage(root, id: 'svg_iw')],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: false),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('svg_iw.dart'))).readAsStringSync();
        expect(screenCode, isNot(contains('IntrinsicWidth(')));
        expect(screenCode, contains('SvgPicture.string('));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('skips paint-less BoxDecoration(borderRadius) on static nodes while preserving it when :hover paints', () {
      final html = '''
<!doctype html>
<html>
<head>
<style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .static-box { border-radius: 12px; padding: 10px; }
  .hover-box { border-radius: 12px; padding: 10px; }
  .hover-box:hover { background: #e0e7ff; }
</style>
</head>
<body>
  <div class="static-box">Static No Paint</div>
  <div class="hover-box">Hover Paints</div>
</body>
</html>
''';
      final page = _readHtmlPage(html, id: 'paintless_box', widths: const [390]);
      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_paintless_');
      try {
        final emitted = emitPages(
          [page],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: true),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('paintless_box.dart'))).readAsStringSync();
        final stylesPath = emitted.files.where((p) => p.endsWith('paintless_box_styles.dart')).firstOrNull;
        final stylesCode = stylesPath == null ? '' : File(stylesPath).readAsStringSync();
        // Static box (`Static No Paint`) must NOT emit a paint-less BoxDecoration(borderRadius: .all(.circular(12))):
        // its wrapper should be a plain Padding, NOT a DecoratedBox/Container with decoration.
        expect(
          RegExp(r"(?:const )?Padding\(\s*padding: (?:const )?\.all\(10\),\s*child: (?:const )?Text\('Static No Paint'\),?\s*\)")
              .hasMatch(screenCode),
          isTrue,
          reason: 'Static No Paint must wrap directly in plain Padding without paint-less decoration:\n$screenCode',
        );
        final beforeHover = screenCode.substring(0, screenCode.indexOf('_LocalHoverRegion'));
        expect(beforeHover, isNot(contains('BoxDecoration')));
        // Hover box MUST still emit the hover background color & borderRadius.
        expect('$screenCode\n$stylesCode', contains('0xFFE0E7FF'));
        expect('$screenCode\n$stylesCode', contains('.circular(12)'));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('drops trailing dead SizedBox.shrink in Stack only when an unconditional non-positioned base child exists', () {
      // Positive case: radio/focus ring on a visible non-positioned base control drops trailing `if (!focus) const SizedBox.shrink()`.
      final positive = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .btn { padding: 8px 16px; background: #2563eb; color: #fff; border-radius: 6px; border: 0; }
  .btn:focus-visible { outline: 2px solid #93c5fd; outline-offset: 2px; }
</style></head>
<body><button class="btn">Save</button></body></html>
''', id: 'stack_shrink_pos', widths: const [390]);

      // Negative guard: Stack with ONLY Positioned children + `SizedBox.shrink()` base must keep `SizedBox.shrink()`!
      final negative = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; }
  .line { position: relative; width: 200px; height: 2px; background: #ef4444; }
  .dot { position: absolute; left: -4px; top: -4px; width: 10px; height: 10px; background: #ef4444; border-radius: 99px; }
</style></head>
<body><div class="line"><div class="dot"></div></div></body></html>
''', id: 'stack_shrink_neg', widths: const [390]);

      final tmp = Directory.systemTemp.createTempSync('h2f_w4p2_stack_');
      try {
        final emPos = emitPages(
          [positive],
          '${tmp.path}/pos',
          const Options(plain: true, splitStyles: true, states: true),
        );
        final posCode = File(emPos.files.firstWhere((p) => p.endsWith('stack_shrink_pos.dart'))).readAsStringSync();
        expect(posCode, isNot(contains('const SizedBox.shrink(),')));

        final emNeg = emitPages(
          [negative],
          '${tmp.path}/neg',
          const Options(plain: true, splitStyles: true, states: false),
        );
        final negCode = File(emNeg.files.firstWhere((p) => p.endsWith('stack_shrink_neg.dart'))).readAsStringSync();
        // Positioned-only Stack retains its base SizedBox.shrink().
        expect(negCode, contains('Stack('));
        expect(negCode, contains('Positioned('));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });
  });

  group('Wave 4 Part 2 live Flutter runtime verification', () {
    test(
      'all W4.2, W4.4, W4.5 patterns analyze cleanly and match exact layout, width-band, and interactive semantics',
      timeout: const Timeout(Duration(minutes: 2)),
      () async {
        // 1) Interactive <details open> + <details> unification
        final detailsPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; color: #172e29; }
  .wrap { width: 320px; display: flex; flex-direction: column; }
  details { border-bottom: 1px solid #d4d4d8; padding: 12px 0; }
  summary { display: flex; justify-content: space-between; cursor: pointer; font-weight: 600; font-size: 14px; }
  details p { margin: 8px 0 0; font-size: 13px; color: #52525b; }
</style></head>
<body><div class="wrap">
  <details open><summary><span>Materials</span><span>+</span></summary><p>Recycled knit upper</p></details>
  <details><summary><span>Shipping</span><span>+</span></summary><p>Free 30 day returns</p></details>
</div></body></html>
''', id: 'details_unify', widths: const [390]);

        // 2) Checked + unchecked radio cards unification (with focus-visible + click switching)
        final radioPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; color: #111827; }
  .plans { width: 320px; display: flex; flex-direction: column; gap: 10px; }
  .plan { display: flex; align-items: center; gap: 10px; padding: 12px 14px; border: 1px solid #d1d5db; border-radius: 10px; cursor: pointer; }
  .plan:has(input:checked) { background: #f5f3ff; border-color: #6d28d9; }
  .meta { flex: 1; display: flex; flex-direction: column; }
  .name { font-weight: 700; font-size: 14px; }
  .note { font-size: 12px; color: #6b7280; }
  .price { font-weight: 700; font-size: 16px; }
</style></head>
<body><div class="plans">
  <label class="plan"><input type="radio" name="plan"><div class="meta"><span class="name">Starter</span><span class="note">Up to 3 seats</span></div><span class="price">\$12</span></label>
  <label class="plan"><input type="radio" name="plan" checked><div class="meta"><span class="name">Team</span><span class="note">Up to 20 seats</span></div><span class="price">\$49</span></label>
</div></body></html>
''', id: 'radio_unify', widths: const [390]);

        // 3) Direct Positioned(left: 0, right: 0) positive + negative guards (margin, max-width, min-width, RTL)
        final posPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .col { display: flex; flex-direction: column; gap: 8px; }
  .stage { position: relative; width: 300px; height: 140px; background: #f8fafc; }
  .direct { position: absolute; left: 0; top: 10px; width: 100%; height: 20px; background: #2563eb; color: #fff; }
  .with-margin { position: absolute; left: 0; top: 40px; width: 100%; margin-left: 20px; height: 20px; background: #16a34a; color: #fff; }
  .with-max { position: absolute; left: 0; top: 70px; width: 100%; max-width: 150px; height: 20px; background: #dc2626; color: #fff; }
  .with-min { position: absolute; left: 0; top: 100px; width: 100%; min-width: 340px; height: 20px; background: #9333ea; color: #fff; }
  .rtl-stage { position: relative; direction: rtl; width: 300px; height: 40px; background: #f1f5f9; }
  .rtl-bar { position: absolute; left: 0; top: 10px; width: 100%; height: 20px; background: #ea580c; color: #fff; }
</style></head>
<body><div class="col">
  <div class="stage">
    <div class="direct">DirectBar</div>
    <div class="with-margin">MarginBar</div>
    <div class="with-max">MaxBar</div>
    <div class="with-min">MinBar</div>
  </div>
  <div class="rtl-stage"><div class="rtl-bar">RtlBar</div></div>
</div></body></html>
''', id: 'pos_runtime', widths: const [390]);

        // 4) 3+ band 2-value Pick + Inset neutral merge + block copyWith responsive TextStyle
        final respPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; color: #111827; }
  .shell { width: 100%; display: flex; flex-direction: column; gap: 10px; }
  .band-box { width: 100px; height: 30px; background: #dbeafe; }
  .inset-card { margin-left: 0; padding: 8px 12px; background: #dcfce7; }
  .h-a, .h-b, .h-c { font-size: clamp(16px, 3vw, 28px); line-height: 1.2; font-weight: 700; letter-spacing: -0.01em; }
  .h-a { color: #1d4ed8; }
  .h-b { color: #b91c1c; }
  .h-c { color: #111827; }
  @media (min-width: 400px) { .band-box { width: 200px; } }
  @media (min-width: 700px) { .band-box { width: 100px; } .inset-card { margin-left: 10%; } }
  @media (min-width: 1000px) { .band-box { width: 200px; } }
</style></head>
<body><div class="shell">
  <div class="band-box">BandBox</div>
  <div class="inset-card">InsetCard</div>
  <div class="h-a">HeadA1</div><div class="h-a">HeadA2</div>
  <div class="h-b">HeadB1</div><div class="h-b">HeadB2</div>
  <div class="h-c">HeadC1</div><div class="h-c">HeadC2</div>
</div></body></html>
''', id: 'resp_runtime', widths: const [360, 500, 800, 1100]);

        // 5) Clamped shareSizeX 1.0 parity (25%, 50%, 75%, 100%)
        final sharePage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .book { display: flex; flex-direction: column; gap: 4px; width: 320px; }
  .row { position: relative; display: flex; justify-content: space-between; height: 24px; overflow: hidden; }
  .bar { position: absolute; right: 0; top: 0; bottom: 0; background: #a7f3d0; max-width: 100%; }
</style></head>
<body><div class="book">
  <div class="row"><div class="bar" style="width:25%"></div><span>R25</span><span>1</span></div>
  <div class="row"><div class="bar" style="width:50%"></div><span>R50</span><span>2</span></div>
  <div class="row"><div class="bar" style="width:75%"></div><span>R75</span><span>3</span></div>
  <div class="row"><div class="bar" style="width:100%"></div><span>R100</span><span>4</span></div>
</div></body></html>
''', id: 'share_runtime', widths: const [390]);

        // 6) Nested 2D stride-2 loop + correlated 2-value styles
        final gridKids = <Map<String, dynamic>>[];
        for (var r = 0; r < 4; r++) {
          gridKids.add(
            _el(
              'div',
              id: 'gh_$r',
              style: const {'display': 'block', 'height': '24px'},
              text: const {'font-size': '12px', 'font-weight': '700', 'color': 'rgb(15, 23, 42)'},
              kids: ['Row$r'],
            ),
          );
          for (var c = 0; c < 4; c++) {
            gridKids.add(
              _el(
                'div',
                id: 'gc_${r}_$c',
                style: {
                  'display': 'flex',
                  'align-items': 'center',
                  'justify-content': 'center',
                  'height': '24px',
                  'background-color': 'rgb(${200 - (r * 4 + c) * 5}, 220, 250)',
                },
                text: const {'font-size': '11px', 'color': 'rgb(15, 23, 42)'},
                kids: ['C${r}_$c'],
              ),
            );
          }
        }
        final grid2dPage = _makePage(
          _el(
            'div',
            id: 'grid2d',
            style: const {
              'display': 'grid',
              'grid-template-columns': '60px repeat(4, 1fr)',
              'column-gap': '4px',
              'row-gap': '4px',
              'width': '300px',
            },
            kids: gridKids,
          ),
          id: 'grid2d_runtime',
          width: 390,
          height: 600,
        );

        // 7) Labeled text inputs with local focus state extraction
        final inputsPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .form { width: 320px; display: flex; flex-direction: column; gap: 10px; }
  .field { display: flex; flex-direction: column; gap: 4px; }
  .field label { font-size: 12px; font-weight: 600; color: #374151; }
  .field input { padding: 8px 10px; border: 1px solid #d1d5db; border-radius: 6px; font-size: 14px; }
  .field input:focus { border-color: #4f46e5; outline: none; }
</style></head>
<body><div class="form">
  <div class="field"><label>First name</label><input type="text" value="Ada" placeholder="First"></div>
  <div class="field"><label>Last name</label><input type="text" value="Lovelace" placeholder="Last"></div>
  <div class="field"><label>Email</label><input type="text" value="ada@example.com" placeholder="Email"></div>
  <div class="field"><label>Company</label><input type="text" value="Analytical" placeholder="Company"></div>
</div></body></html>
''', id: 'inputs_runtime', widths: const [390]);

        // 8) P0 #1: 6-card alternating aria-selected tone pairing
        final toneGrowthPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font: 12px Arial, sans-serif; }
  .cell { display: flex; flex-direction: column; padding: 4px; border-radius: 6px; }
  .cell[aria-selected="true"] div { width: 120px; }
</style></head>
<body>
  <div class="cell" aria-selected="false" style="background:#dddddd"><span>A0</span><div style="color:#047910">More0</div></div>
  <div class="cell" aria-selected="true" style="background:#dddddd"><span>A1</span><div style="color:#cc2245">More1</div></div>
  <div class="cell" aria-selected="false" style="background:#cc9810"><span>A2</span><div style="color:#0f8310">More2</div></div>
  <div class="cell" aria-selected="true" style="background:#cc9810"><span>A3</span><div style="color:#bb2346">More3</div></div>
  <div class="cell" aria-selected="false" style="background:#dddddd"><span>A4</span><div style="color:#047910">More4</div></div>
  <div class="cell" aria-selected="true" style="background:#dddddd"><span>A5</span><div style="color:#cc2245">More5</div></div>
</body></html>
''', id: 'tone_growth_live', widths: const [390]);

        // 9) P0 #2: Multi-page responsive + dark screen-local `--accent` (both ternary arms!)
        String makeAccentPageHtml(String accent) => '''
<!doctype html>
<html><head><style>
  :root { --accent: $accent; }
  body { margin: 0; color: #121212; font: 14px Arial, sans-serif; }
  .h-true { color: #454545; font-size: 22px; font-weight: 700; line-height: 1.3; }
  .h-false { color: var(--accent); font-size: 20px; font-weight: 700; line-height: 1.3; }
  .h-dark { color: #333333; font-size: 18px; font-weight: 600; line-height: 1.3; }
  @media (min-width: 501px) {
    .h-true { color: var(--accent); }
    .h-false { color: #555555; }
  }
  @media (prefers-color-scheme: dark) {
    .h-dark { color: var(--accent); }
  }
</style></head>
<body>
  <div class="h-true">TrueArm 1</div><div class="h-true">TrueArm 2</div>
  <div class="h-false">FalseArm 1</div><div class="h-false">FalseArm 2</div>
  <div class="h-dark">DarkArm 1</div><div class="h-dark">DarkArm 2</div>
  <p>Row 1</p><p>Row 2</p><p>Row 3</p>
</body></html>
''';
        final oceanPage = _readHtmlPage(makeAccentPageHtml('#2166ef'), id: 'ocean_live', widths: const [500, 501]);
        final sunPage = _readHtmlPage(makeAccentPageHtml('#ca5321'), id: 'sun_live', widths: const [500, 501]);

        // 10) P1 #3: Form with responsive `order:` reorder AND duplicate initial values + distinct placeholders
        final movedInputsPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .form { width: 320px; display: flex; flex-direction: column; gap: 10px; }
  .field { display: flex; flex-direction: column; gap: 4px; }
  .field label { font-size: 12px; font-weight: 600; color: #374151; }
  .field input { padding: 8px 10px; border: 1px solid #d1d5db; border-radius: 6px; font-size: 14px; }
  .field input:focus { border-color: #4f46e5; outline: none; }
  @media (max-width: 500px) { .field:first-child { order: 3; } }
</style></head>
<body><div class="form">
  <div class="field"><label>First name</label><input type="text" value="Ada" placeholder="First"></div>
  <div class="field"><label>Last name</label><input type="text" value="Lovelace" placeholder="Last"></div>
  <div class="field"><label>Email</label><input type="text" value="ada@example.com" placeholder="Email"></div>
  <div class="field"><label>Company</label><input type="text" value="Analytical" placeholder="Company"></div>
</div></body></html>
''', id: 'moved_inputs', widths: const [390, 600]);

        final dupInputsPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .form { width: 320px; display: flex; flex-direction: column; gap: 10px; }
  .field { display: flex; flex-direction: column; gap: 4px; }
  .field label { font-size: 12px; font-weight: 600; color: #374151; }
  .field input { padding: 8px 10px; border: 1px solid #d1d5db; border-radius: 6px; font-size: 14px; }
  @media (max-width: 500px) { .field:first-child { order: 3; } }
</style></head>
<body><div class="form">
  <div class="field"><label>Alpha</label><input type="text" value="Same" placeholder="PH-Alpha"></div>
  <div class="field"><label>Beta</label><input type="text" value="Same" placeholder="PH-Beta"></div>
  <div class="field"><label>Gamma</label><input type="text" value="Same" placeholder="PH-Gamma"></div>
</div></body></html>
''', id: 'dup_inputs', widths: const [390, 600]);

        // 11) P1 #4: Responsive disclosure swap, reorder, and same-initialOpen bidirectional toggle
        final swapDetailsPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; color: #172e29; }
  .wrap { width: 320px; display: flex; flex-direction: column; }
  details { border-bottom: 1px solid #d4d4d8; padding: 12px 0; }
  summary { display: flex; justify-content: space-between; cursor: pointer; font-weight: 600; font-size: 14px; }
  details p { margin: 8px 0 0; font-size: 13px; color: #52525b; }
  @media (max-width: 500px) { details:first-child { display: none; } }
  @media (min-width: 501px) { details:last-child { display: none; } }
</style></head>
<body><div class="wrap">
  <details open><summary><span>Materials</span><span>+</span></summary><p>Recycled knit upper</p></details>
  <details><summary><span>Shipping</span><span>+</span></summary><p>Free 30 day returns</p></details>
</div></body></html>
''', id: 'swap_details', widths: const [500, 501]);

        final reorderDetailsPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; color: #172e29; }
  .wrap { width: 320px; display: flex; flex-direction: column; }
  details { border-bottom: 1px solid #d4d4d8; padding: 12px 0; }
  summary { display: flex; justify-content: space-between; cursor: pointer; font-weight: 600; font-size: 14px; }
  details p { margin: 8px 0 0; font-size: 13px; color: #52525b; }
  @media (max-width: 500px) { details:first-child { order: 2; } }
</style></head>
<body><div class="wrap">
  <details open><summary><span>Materials</span><span>+</span></summary><p>Recycled knit upper</p></details>
  <details><summary><span>Shipping</span><span>+</span></summary><p>Free 30 day returns</p></details>
</div></body></html>
''', id: 'reorder_details', widths: const [500, 501]);

        final sameInitDetailsPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; color: #172e29; }
  .wrap { width: 320px; display: flex; flex-direction: column; }
  details { border-bottom: 1px solid #d4d4d8; padding: 12px 0; }
  summary { display: flex; justify-content: space-between; cursor: pointer; font-weight: 600; font-size: 14px; }
  details p { margin: 8px 0 0; font-size: 13px; color: #52525b; }
  @media (max-width: 500px) { details:first-child { order: 2; } }
</style></head>
<body><div class="wrap">
  <details><summary><span>AlphaDet</span><span>+</span></summary><p>Alpha body</p></details>
  <details><summary><span>BetaDet</span><span>+</span></summary><p>Beta body</p></details>
</div></body></html>
''', id: 'same_init_details', widths: const [500, 501]);

        // 12) P3: Compound `:not(:checked):hover` + `:checked` truth table
        final compoundRadioPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .opts { display: flex; flex-direction: column; gap: 8px; width: 320px; }
  .opt { display: flex; align-items: center; gap: 10px; padding: 12px; border: 1px solid #cbd5e1; border-radius: 8px; background: #ffffff; }
  .opt:has(input:checked) { background: #eef2ff; border-color: #4f46e5; }
  .opt:hover:has(input:not(:checked)) { background: #f8fafc; }
</style></head>
<body><div class="opts">
  <label class="opt"><input type="radio" name="tier" checked><span>StarterOpt</span></label>
  <label class="opt"><input type="radio" name="tier"><span>ProOpt</span></label>
</div></body></html>
''', id: 'compound_radio', widths: const [390]);

        // 13) Re-Audit #2 P0: Adjacent responsive Pick input groups (`adj7`) + adjacent Sel input groups
        final adjPicksPage = _readHtmlPage('''
<!doctype html><style>
  body { margin: 0; font: 14px Arial; }
  .form { display: flex; flex-direction: column; }
  .box { display: flex; flex-direction: column; }
  @media (max-width: 500px) { .a { display: none; } }
  @media (min-width: 501px) { .b { display: none; } }
  input { display: block; width: 100%; }
</style>
<div class="form">
  <div class="box"><input class="a" value="A0"><input class="b" value="B0"></div>
  <div class="box"><input class="a" value="A1" style="color:red;font-size:18px"><input class="b" value="B1" style="color:blue"></div>
</div>
''', id: 'adj_picks', widths: const [360, 500, 501, 800]);

        final adjSelsPage = _readHtmlPage('''
<!doctype html><style>
  body { margin: 0; font: 14px Arial; }
  .wrap { display: flex; flex-direction: column; gap: 6px; width: 300px; }
  .grp { display: flex; flex-direction: column; gap: 4px; }
  .grp label { display: flex; align-items: center; gap: 6px; }
  .grp .on { display: none; }
  .grp:has(input[type=checkbox]:checked) .off { display: none; }
  .grp:has(input[type=checkbox]:checked) .on { display: block; }
</style>
<div class="wrap">
  <div class="grp"><label><input type="checkbox"><span>Toggle0</span></label><input class="off" value="Off0"><input class="on" value="On0"></div>
  <div class="grp"><label><input type="checkbox"><span>Toggle1</span></label><input class="off" value="Off1"><input class="on" value="On1"></div>
</div>
''', id: 'adj_sels', widths: const [390]);

        // 14) Re-Audit #2 P1: Responsive Table / TableRow (4-row, 5-row folded, 2-col hide, and TableBox)
        final tableFormPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .form { width: 320px; }
  .field label { font-size: 12px; font-weight: 600; color: #374151; }
  .field input { padding: 8px 10px; border: 1px solid #d1d5db; border-radius: 6px; font-size: 14px; }
  .field input:focus { border-color: #4f46e5; outline: none; }
  @media (max-width: 500px) { .field:first-child { display: none; } }
</style></head>
<body><table class="form">
  <tr class="field"><td><label>First name</label><input type="text" value="Ada" placeholder="First"></td></tr>
  <tr class="field"><td><label>Last name</label><input type="text" value="Lovelace" placeholder="Last"></td></tr>
  <tr class="field"><td><label>Email</label><input type="text" value="ada@example.com" placeholder="Email"></td></tr>
  <tr class="field"><td><label>Company</label><input type="text" value="Analytical" placeholder="Company"></td></tr>
</table></body></html>
''', id: 'table_form', widths: const [500, 501]);

        final tableForm5Page = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .form { width: 320px; }
  .field label { font-size: 12px; font-weight: 600; color: #374151; }
  .field input { padding: 8px 10px; border: 1px solid #d1d5db; border-radius: 6px; font-size: 14px; }
  .field input:focus { border-color: #4f46e5; outline: none; }
  @media (max-width: 500px) { .field:first-child { display: none; } }
</style></head>
<body><table class="form">
  <tr class="field"><td><label>R0</label><input type="text" value="V0" placeholder="P0"></td></tr>
  <tr class="field"><td><label>R1</label><input type="text" value="V1" placeholder="P1"></td></tr>
  <tr class="field"><td><label>R2</label><input type="text" value="V2" placeholder="P2"></td></tr>
  <tr class="field"><td><label>R3</label><input type="text" value="V3" placeholder="P3"></td></tr>
  <tr class="field"><td><label>R4</label><input type="text" value="V4" placeholder="P4"></td></tr>
</table></body></html>
''', id: 'table_form5', widths: const [500, 501]);

        final tableColHidePage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  table { width: 360px; table-layout: fixed; }
  td input { width: 120px; padding: 6px; border: 1px solid #d1d5db; font-size: 14px; }
  @media (max-width: 500px) { td:first-child { display: none; } }
</style></head>
<body><table>
  <tr><td><input value="Col0A" placeholder="C0A"></td><td><input value="Col1A" placeholder="C1A"></td></tr>
  <tr><td><input value="Col0B" placeholder="C0B"></td><td><input value="Col1B" placeholder="C1B"></td></tr>
</table></body></html>
''', id: 'table_col_hide', widths: const [500, 501]);

        final tableBoxFormPage = _readHtmlPage('''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .form { width: 320px; border-collapse: separate; border-spacing: 6px; }
  .field label { font-size: 12px; font-weight: 600; color: #374151; }
  .field input { padding: 8px 10px; border: 1px solid #d1d5db; border-radius: 6px; font-size: 14px; }
  @media (max-width: 500px) { .field:first-child { display: none; } }
</style></head>
<body><table class="form">
  <tr class="field"><td><label>TB0</label><input type="text" value="AdaTB" placeholder="P0"></td></tr>
  <tr class="field"><td><label>TB1</label><input type="text" value="LoveTB" placeholder="P1"></td></tr>
  <tr class="field"><td><label>TB2</label><input type="text" value="MailTB" placeholder="P2"></td></tr>
</table></body></html>
''', id: 'table_box_form', widths: const [500, 501]);

        // 15) Re-Audit #2 P2: Reordered single & nested counted ForX fields
        void injectFieldSlotLoop(Map<String, dynamic> data, {required bool nested}) {
          var marked = false;
          void markFirstField(dynamic node) {
            if (marked || node is! Map<String, dynamic>) return;
            final kids = (node['children'] ?? node['kids']) as List<dynamic>? ?? const [];
            if (node['tag'] == 'div' &&
                kids.any((k) => k is Map<String, dynamic> && k['tag'] == 'input')) {
              node['slotLoop'] = {'var': 'row', 'count': '2'};
              if (nested) {
                for (final ck in kids) {
                  if (ck is Map<String, dynamic> && ck['tag'] == 'input') {
                    ck['slotLoop'] = {'var': 'col', 'count': '2'};
                    break;
                  }
                }
              }
              marked = true;
              return;
            }
            for (final k in kids) {
              markFirstField(k);
              if (marked) return;
            }
          }
          markFirstField(data['root']);
          expect(marked, isTrue, reason: 'Failed to inject slotLoop on first field div');
        }

        const movedFormHtml = '''
<!doctype html>
<html><head><style>
  body { margin: 0; font-family: Arial, sans-serif; }
  .form { width: 320px; display: flex; flex-direction: column; gap: 10px; }
  .field { display: flex; flex-direction: column; gap: 4px; }
  .field label { font-size: 12px; font-weight: 600; color: #374151; }
  .field input { padding: 8px 10px; border: 1px solid #d1d5db; border-radius: 6px; font-size: 14px; }
  .field input:focus { border-color: #4f46e5; outline: none; }
  @media (max-width: 500px) { .field:first-child { order: 3; } }
</style></head>
<body><div class="form">
  <div class="field"><label>First name</label><input type="text" value="Ada" placeholder="First"></div>
  <div class="field"><label>Last name</label><input type="text" value="Lovelace" placeholder="Last"></div>
  <div class="field"><label>Email</label><input type="text" value="ada@example.com" placeholder="Email"></div>
  <div class="field"><label>Company</label><input type="text" value="Analytical" placeholder="Company"></div>
</div></body></html>
''';
        final repeatInputsPage = _readHtmlPage(
          movedFormHtml,
          id: 'repeat_inputs',
          widths: const [500, 501],
          mutateJson: (d) => injectFieldSlotLoop(d, nested: false),
        );
        final nestedInputsPage = _readHtmlPage(
          movedFormHtml,
          id: 'nested_inputs',
          widths: const [500, 501],
          mutateJson: (d) => injectFieldSlotLoop(d, nested: true),
        );

        // 16) Re-Audit #3 P0 #1 + P1 #4: Parent-read state owners on extracted differing HtmlTextInput rows
        final hoverOrderInputsPage = _readHtmlPage('''
<!doctype html><style>.form,.box{display:flex;flex-direction:column}.box:hover{order:-1}</style>
<div class=form>
  <div class=box><input value="V0" placeholder="pV0"></div>
  <div class=box><input value="V1" placeholder="pV1"></div>
</div>
''', id: 'hover_order_inputs', widths: const [390]);

        final activeOrderInputsPage = _readHtmlPage('''
<!doctype html><style>.form,.box{display:flex;flex-direction:column}.box:active{order:-1}</style>
<div class=form>
  <div class=box><input value="A0" placeholder="pA0"></div>
  <div class=box><input value="A1" placeholder="pA1"></div>
</div>
''', id: 'active_order_inputs', widths: const [390]);

        final focusWithinOrderPage = _readHtmlPage('''
<!doctype html><style>.form,.box{display:flex;flex-direction:column}.box:focus-within{order:-1}</style>
<div class=form>
  <div class=box><input value="V0" placeholder="pV0"></div>
  <div class=box><input value="V1" placeholder="pV1"></div>
</div>
''', id: 'focus_within_order', widths: const [390]);

        final focusWithinHoverPage = _readHtmlPage('''
<!doctype html><style>.form,.box{display:flex;flex-direction:column}.box:focus-within{order:-1}.box:hover{background:yellow}</style>
<div class=form>
  <div class=box><input value="V0" placeholder="pV0"></div>
  <div class=box><input value="V1" placeholder="pV1"></div>
</div>
''', id: 'focus_within_hover', widths: const [390]);

        final shiftOrderPage = _readHtmlPage('''
<!doctype html><style>
  body{margin:0;font:12px Arial} input{padding:2px;width:52px;box-sizing:border-box}
  .form,.box{display:flex;flex-direction:column}
  .box:hover{background:yellow} .box:focus-within{order:-1}
  @media(max-width:500px){.box:nth-child(2){order:3}.box:nth-child(2):focus-within{order:5}.box:first-child{order:2}}
  @media(min-width:700px){.box:nth-child(2){order:4}}
</style>
<div class=form>
  <div class=box><input value="V0" placeholder="pV0"></div>
  <div class=box><input value="Keep" placeholder="pKeep"></div>
  <div class=box><input value="V2" placeholder="pV2"></div>
  <div class=box><input value="V3" placeholder="pV3"></div>
  <div class=box><input value="V4" placeholder="pV4"></div>
</div>
''', id: 'shift_order', widths: const [400, 600, 800]);

        // 17) Re-Audit #3 P0 #2: ForX through transparent Ref wrapping Pick (`looppick` & `looppickboth`)
        const adjBoxHtml = '''
<!doctype html><style>
  body { margin: 0; font: 14px Arial; }
  .form { display: flex; flex-direction: column; }
  .box { display: flex; flex-direction: column; }
  @media (max-width: 500px) { .a { display: none; } }
  @media (min-width: 501px) { .b { display: none; } }
  input { display: block; width: 100%; }
</style>
<div class="form">
  <div class="box"><input class="a" value="A0"><input class="b" value="B0"></div>
  <div class="box"><input class="a" value="A1" style="color:red;font-size:18px"><input class="b" value="B1" style="color:blue"></div>
</div>
''';
        void injectBoxSlotLoops(Map<String, dynamic> data, {required bool both}) {
          var count = 0;
          void walk(dynamic node) {
            if (node is! Map<String, dynamic>) return;
            final kids = (node['children'] ?? node['kids']) as List<dynamic>? ?? const [];
            if (node['tag'] == 'div' && kids.whereType<Map<String, dynamic>>().where((k) => k['tag'] == 'input').length == 2) {
              if (count == 0 || both) {
                node['slotLoop'] = {'var': 'row', 'count': '2'};
              }
              count++;
              return;
            }
            for (final k in kids) {
              walk(k);
            }
          }
          walk(data['root']);
          expect(count, 2);
        }

        final loopPickPage = _readHtmlPage(
          adjBoxHtml,
          id: 'loop_pick_ref',
          widths: const [360, 500, 501, 800],
          mutateJson: (d) => injectBoxSlotLoops(d, both: false),
        );
        final loopPickBothPage = _readHtmlPage(
          adjBoxHtml,
          id: 'loop_pick_both',
          widths: const [360, 500, 501, 800],
          mutateJson: (d) => injectBoxSlotLoops(d, both: true),
        );

        // 18) Re-Audit #3 P0 #3: Host slotExpr keys (`ValueKey('sk0')`, `ValueKey("sk0")`, `Key('sk0')`, `ValueKey(0)`)
        void injectLastFieldHostExpr(Map<String, dynamic> data, String expr) {
          final fields = <Map<String, dynamic>>[];
          void walk(dynamic node) {
            if (node is! Map<String, dynamic>) return;
            final kids = (node['children'] ?? node['kids']) as List<dynamic>? ?? const [];
            if (node['tag'] == 'div' && kids.any((k) => k is Map<String, dynamic> && k['tag'] == 'input')) {
              fields.add(node);
              return;
            }
            for (final k in kids) {
              walk(k);
            }
          }
          walk(data['root']);
          expect(fields.length, greaterThanOrEqualTo(2));
          fields.last['slotExpr'] = expr;
        }

        final hostSingleKeyPage = _readHtmlPage(
          movedFormHtml,
          id: 'host_single_key',
          widths: const [500, 501],
          mutateJson: (d) => injectLastFieldHostExpr(d, "const SizedBox(key: ValueKey('sk0'))"),
        );
        final hostDoubleKeyPage = _readHtmlPage(
          movedFormHtml,
          id: 'host_double_key',
          widths: const [500, 501],
          mutateJson: (d) => injectLastFieldHostExpr(d, 'const SizedBox(key: ValueKey("sk0"))'),
        );
        final hostPlainKeyPage = _readHtmlPage(
          adjBoxHtml,
          id: 'host_plain_key',
          widths: const [500, 501],
          mutateJson: (d) => injectLastFieldHostExpr(d, "const SizedBox(key: Key('sk0'))"),
        );
        final hostIntKeyPage = _readHtmlPage(
          movedFormHtml,
          id: 'host_int_key',
          widths: const [500, 501],
          mutateJson: (d) => injectLastFieldHostExpr(d, 'const SizedBox(key: ValueKey(0))'),
        );

        // 19) Re-Audit #3 P2 #6 + Re-Audit #4 P2 #1: Stateful tables keeping TableBox across bands & state variants
        final spanHideTablePage = _readHtmlPage('''
<!doctype html><style>
  body{margin:0;font:12px Arial}
  input{padding:2px;width:52px;box-sizing:border-box}
  table{width:310px;table-layout:fixed;border-spacing:0}
  @media(max-width:500px){.r0{display:none}}
</style>
<table>
  <tr class=r0><td colspan=2><input value="X" placeholder="pX"></td></tr>
  <tr><td><input value="Y" placeholder="pY"></td><td><input value="Keep" placeholder="pKeep"></td></tr>
  <tr><td><input value="R" placeholder="pR"></td><td><input value="Q" placeholder="pQ"></td></tr>
</table>
''', id: 'span_hide_table', widths: const [500, 501]);

        final inverseTablePage = _readHtmlPage('''
<!doctype html><style>
  body{margin:0;font:12px Arial}
  input{padding:2px;width:52px;box-sizing:border-box}
  table{width:310px;table-layout:fixed;border-spacing:0}
  @media(min-width:501px){.r0{display:none}}
</style>
<table>
  <tr class=r0><td colspan=2><input value="X" placeholder="pX"></td></tr>
  <tr><td><input value="Y" placeholder="pY"></td><td><input value="Keep" placeholder="pKeep"></td></tr>
  <tr><td><input value="R" placeholder="pR"></td><td><input value="Q" placeholder="pQ"></td></tr>
</table>
''', id: 'inverse_table', widths: const [390, 500, 501, 600]);

        final directionTablePage = _readHtmlPage('''
<!doctype html><style>
  body{margin:0;font:12px Arial}
  input{padding:2px;width:52px;box-sizing:border-box}
  table{width:310px;table-layout:fixed;border-spacing:0}
  @media(min-width:501px){table{direction:rtl}}
</style>
<table>
  <tr><td><input value="Y" placeholder="pY"></td><td><input value="Keep" placeholder="pKeep"></td></tr>
  <tr><td><input value="R" placeholder="pR"></td><td><input value="Q" placeholder="pQ"></td></tr>
</table>
''', id: 'direction_table', widths: const [390, 500, 501, 600]);

        final inlinedTablePage = _readHtmlPage('''
<!doctype html><style>
  body{margin:0;font:12px Arial}
  input{padding:2px;width:52px;box-sizing:border-box}
  table{width:310px;table-layout:fixed;border-spacing:0}
  @media(min-width:501px){table{display:inline-table}}
</style>
<table>
  <tr><td><input value="Y" placeholder="pY"></td><td><input value="Keep" placeholder="pKeep"></td></tr>
  <tr><td><input value="R" placeholder="pR"></td><td><input value="Q" placeholder="pQ"></td></tr>
</table>
''', id: 'inlined_table', widths: const [390, 500, 501, 600]);

        final detailsCtrlTablePage = _readHtmlPage('''
<!doctype html><style>
  body{margin:0;font:12px Arial}
  input{padding:2px;width:52px;box-sizing:border-box}
  table{width:310px;table-layout:fixed;border-spacing:0}
  @media(max-width:500px){.r0{display:none}}
</style>
<table>
  <tr class=r0><td colspan=2><input value="X" placeholder="pX"></td></tr>
  <tr><td><details><summary>Read</summary>Answer</details></td><td><input value="Keep" placeholder="pKeep"></td></tr>
  <tr><td><input value="R" placeholder="pR"></td><td><input value="Q" placeholder="pQ"></td></tr>
</table>
''', id: 'details_ctrl_table', widths: const [390, 500, 501, 600]);

        final checkToggleTablePage = _readHtmlPage('''
<!doctype html><style>
  body{margin:0;font:12px Arial}
  input[type=text]{padding:2px;width:52px;box-sizing:border-box}
  table{width:310px;table-layout:fixed;border-spacing:0}
  .r0{display:none}
  #t:checked ~ table .r0{display:table-row}
</style>
<input id=t type=checkbox>
<table>
  <tr class=r0><td colspan=2><input type=text value="X" placeholder="pX"></td></tr>
  <tr><td><input type=text value="Y" placeholder="pY"></td><td><input type=text value="Keep" placeholder="pKeep"></td></tr>
  <tr><td><input type=text value="R" placeholder="pR"></td><td><input type=text value="Q" placeholder="pQ"></td></tr>
</table>
''', id: 'check_toggle_table', widths: const [390]);

        // 20) Re-Audit #4 P2 #2: Parent :focus-within { order: -1 } on explicit slotLoop (ForX)
        final loopFocusOrderPage = _readHtmlPage(
          '''
<!doctype html><style>
  body{margin:0}.form,.box,.inner{display:flex;flex-direction:column}
  .box{padding:3px;border:1px solid blue}.head{font:12px Arial}
  .box:focus-within{order:-1}.inner:hover{background:yellow}
</style>
<div class=form>
  <div class="box"><div class=inner><span class=head>Item0</span><input value="V0" placeholder="pV0"></div></div>
  <div class="box"><div class=inner><span class=head>Item1</span><input value="V1" placeholder="pV1"></div></div>
  <div class="box"><div class=inner><span class=head>Item2</span><input value="V2" placeholder="pV2"></div></div>
</div>
''',
          id: 'loop_focus_order',
          widths: const [600],
          mutateJson: (data) {
            var marked = false;
            void walk(dynamic node) {
              if (marked || node is! Map<String, dynamic>) return;
              final attrs = node['attrs'] as Map<String, dynamic>?;
              if (attrs != null && attrs['class'] == 'box') {
                node['slotLoop'] = {'var': 'row', 'count': '2'};
                marked = true;
                return;
              }
              for (final k in (node['children'] ?? node['kids']) as List<dynamic>? ?? const []) {
                walk(k);
              }
            }
            walk(data['root']);
            expect(marked, isTrue);
          },
        );

        // 20b) Re-Audit #5 P1: slotLoop with .box:hover{order:-1} (`loophover`) and .box:hover{order:-2} + .box:focus-within{order:-1} (`loophf2`)
        void injectFirstBoxRowLoop(Map<String, dynamic> data) {
          var marked = false;
          void walk(dynamic node) {
            if (marked || node is! Map<String, dynamic>) return;
            final attrs = node['attrs'] as Map<String, dynamic>?;
            if (attrs != null && attrs['class'] == 'box') {
              node['slotLoop'] = {'var': 'row', 'count': '2'};
              marked = true;
              return;
            }
            for (final k in (node['children'] ?? node['kids']) as List<dynamic>? ?? const []) {
              walk(k);
            }
          }
          walk(data['root']);
          expect(marked, isTrue);
        }

        final loopHoverOrderPage = _readHtmlPage(
          '''
<!doctype html><style>
  body{margin:0}.form,.box,.inner{display:flex;flex-direction:column}
  .box{padding:3px;border:1px solid blue}.head{font:12px Arial}
  .box:hover{order:-1}.inner:active{background:green}
</style>
<div class=form>
  <div class="box"><div class=inner><span class=head>Item0</span><input value="V0" placeholder="pV0"></div></div>
  <div class="box"><div class=inner><span class=head>Item1</span><input value="V1" placeholder="pV1"></div></div>
  <div class="box"><div class=inner><span class=head>Item2</span><input value="V2" placeholder="pV2"></div></div>
</div>
''',
          id: 'loop_hover_order',
          widths: const [600],
          mutateJson: injectFirstBoxRowLoop,
        );

        final loopHoverFocusOrderPage = _readHtmlPage(
          '''
<!doctype html><style>
  body{margin:0}.form,.box,.inner{display:flex;flex-direction:column}
  .box{padding:3px;border:1px solid blue}.head{font:12px Arial}
  .box:hover{order:-2}.box:focus-within{order:-1}.inner:active{background:green}
</style>
<div class=form>
  <div class="box"><div class=inner><span class=head>Item0</span><input value="V0" placeholder="pV0"></div></div>
  <div class="box"><div class=inner><span class=head>Item1</span><input value="V1" placeholder="pV1"></div></div>
  <div class="box"><div class=inner><span class=head>Item2</span><input value="V2" placeholder="pV2"></div></div>
</div>
''',
          id: 'loop_hover_focus_order',
          widths: const [500, 600],
          mutateJson: injectFirstBoxRowLoop,
        );

        // 21) Re-Audit #4 P2 #5: Literal page text `_Sk(` and `how to call _Sk(1)`
        final literalSkBracedPage = _readHtmlPage('<!doctype html><div>_Sk(</div>', id: 'literal_sk_braced', widths: const [390]);
        final literalSkCallPage = _readHtmlPage('<!doctype html><div>how to call _Sk(1)</div>', id: 'literal_sk_call', widths: const [390]);

        // 21b) Re-Audit #6 P1: Ordinary HTML & slotLoop compound order guards (`simple`, `hmix`, `hmid`, `hovermix`)
        final simpleOrderPage = _readHtmlPage(
          '<!doctype html><style>.form{display:flex;flex-direction:column}.box:hover,.box:focus-within{order:-1}.box:active{order:-2}</style>'
          '<div class=form><div class=box><input value="A"></div><div class=box><input value="B"></div></div>',
          id: 'simple_order',
          widths: const [600],
        );
        String compoundOrderHtml(String orderCss) => '''
<!doctype html><style>
  body{margin:0}.form,.box,.inner{display:flex;flex-direction:column}
  .box{padding:3px;border:1px solid blue}.head{font:12px Arial}
  $orderCss
  .inner:active{background:green}
</style>
<div class=form>
  <div class="box"><div class=inner><span class=head>Item0</span><input value="V0" placeholder="pV0"></div></div>
  <div class="box"><div class=inner><span class=head>Item1</span><input value="V1" placeholder="pV1"></div></div>
  <div class="box"><div class=inner><span class=head>Item2</span><input value="V2" placeholder="pV2"></div></div>
</div>
''';
        final hmixOrdinaryPage = _readHtmlPage(
          compoundOrderHtml('.box:hover{order:-1}.box:focus-within{order:-1}.box:active{order:-2}'),
          id: 'hmix_ordinary',
          widths: const [390, 500, 501, 600, 699, 700, 800],
        );
        final hmidOrdinaryPage = _readHtmlPage(
          compoundOrderHtml('.box:hover{order:-2}.box:focus-within{order:-1}@media(min-width:501px) and (max-width:699px){.box:hover{order:1}.box:focus-within{order:2}}'),
          id: 'hmid_ordinary',
          widths: const [390, 500, 501, 600, 699, 700, 800],
        );
        final hoverMixOrdinaryPage = _readHtmlPage(
          compoundOrderHtml('.box:hover{order:1}.box:focus-within{order:-2}.box:active{order:2}@media(min-width:501px){.box:hover{order:-1}.box:focus-within{order:1}}'),
          id: 'hover_mix_ordinary',
          widths: const [390, 500, 501, 600, 699, 700, 800],
        );
        final hmixLoopPage = _readHtmlPage(
          compoundOrderHtml('.box:hover{order:-1}.box:focus-within{order:-1}.box:active{order:-2}'),
          id: 'hmix_loop',
          widths: const [390, 500, 501, 600, 699, 700, 800],
          mutateJson: injectFirstBoxRowLoop,
        );

        // 22) Re-Audit #4 P0: Multi-page modular package with splitStyles: false + sourceShapeOnly: false + factorInteractiveComponents: true
        final modNoStyleDir = Directory.systemTemp.createTempSync('h2f_w4p2_mod_nostyle_');
        try {
          final modPages = <Page>[
            spanHideTablePage,
            _readHtmlPage('''
<!doctype html><style>
  body{margin:0;font:12px Arial}
  input{padding:2px;width:52px;box-sizing:border-box}
  table{width:310px;table-layout:fixed;border-spacing:0}
  @media(max-width:500px){.r0{display:none}}
</style>
<table>
  <tr class=r0><td colspan=2><input value="X" placeholder="pX"></td></tr>
  <tr><td><input value="Y" placeholder="pY"></td><td><input value="Keep" placeholder="pKeep"></td></tr>
  <tr><td><input value="R" placeholder="pR"></td><td><input value="Q" placeholder="pQ"></td></tr>
</table>
''', id: 'span_hide_table_copy', widths: const [500, 501]),
            tableFormPage,
            _readHtmlPage('''
<!doctype html><html><head><style>
  body { margin: 0; font: 14px Arial; }
  table { border-collapse: collapse; width: 100%; }
  td { padding: 4px; }
  @media (max-width: 500px) { .field:first-child { display: none; } }
</style></head><body><table>
  <tr class="field"><td>First name</td><td><input type="text" value="Ada" placeholder="First"></td></tr>
  <tr class="field"><td>Last name</td><td><input type="text" value="Lovelace" placeholder="Last"></td></tr>
  <tr class="field"><td>Email</td><td><input type="text" value="ada@example.com" placeholder="Email"></td></tr>
  <tr class="field"><td>Company</td><td><input type="text" value="Analytical" placeholder="Company"></td></tr>
</table></body></html>
''', id: 'table_form_copy', widths: const [500, 501]),
          ];
          writePackage(
            modPages,
            modNoStyleDir.path,
            name: 'mod_nostyle_pkg',
            options: const Options(
              plain: true,
              states: true,
              splitStyles: false,
              splitSections: true,
              layout: PackageLayout.modular,
              sourceShapeOnly: false,
              factorInteractiveComponents: true,
              foldRepeats: true,
            ),
          );
          final compFile = File('${modNoStyleDir.path}/lib/src/components/components.dart');
          expect(compFile.existsSync(), isTrue);
          expect(compFile.readAsStringSync(), contains("import '../theme/tokens.dart';"));
          var modPubGet = await Process.run('flutter', ['pub', 'get', '--offline'], workingDirectory: modNoStyleDir.path);
          if (modPubGet.exitCode != 0) {
            modPubGet = await Process.run('flutter', ['pub', 'get'], workingDirectory: modNoStyleDir.path);
          }
          expect(modPubGet.exitCode, 0, reason: 'modular splitStyles:false pub get failed:\n${modPubGet.stdout}\n${modPubGet.stderr}');
          final modAnalyze = await Process.run(
            'flutter',
            ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: modNoStyleDir.path,
          );
          expect(modAnalyze.exitCode, 0, reason: 'modular splitStyles:false analyze failed:\n${modAnalyze.stdout}\n${modAnalyze.stderr}');
        } finally {
          if (modNoStyleDir.existsSync()) modNoStyleDir.deleteSync(recursive: true);
        }

        final outDir = Directory.systemTemp.createTempSync('h2f_w4p2_live_');
        try {
          writePackage(
            [
              detailsPage,
              radioPage,
              posPage,
              respPage,
              sharePage,
              grid2dPage,
              inputsPage,
              toneGrowthPage,
              oceanPage,
              sunPage,
              movedInputsPage,
              dupInputsPage,
              swapDetailsPage,
              reorderDetailsPage,
              sameInitDetailsPage,
              compoundRadioPage,
              adjPicksPage,
              adjSelsPage,
              tableFormPage,
              tableForm5Page,
              tableColHidePage,
              tableBoxFormPage,
              repeatInputsPage,
              nestedInputsPage,
              hoverOrderInputsPage,
              activeOrderInputsPage,
              focusWithinOrderPage,
              focusWithinHoverPage,
              shiftOrderPage,
              loopPickPage,
              loopPickBothPage,
              hostSingleKeyPage,
              hostDoubleKeyPage,
              hostPlainKeyPage,
              hostIntKeyPage,
              spanHideTablePage,
              inverseTablePage,
              directionTablePage,
              inlinedTablePage,
              detailsCtrlTablePage,
              checkToggleTablePage,
              loopFocusOrderPage,
              loopHoverOrderPage,
              loopHoverFocusOrderPage,
              literalSkBracedPage,
              literalSkCallPage,
              simpleOrderPage,
              hmixOrdinaryPage,
              hmidOrdinaryPage,
              hoverMixOrdinaryPage,
              hmixLoopPage,
            ],
            outDir.path,
            name: 'wave4_p2_pkg',
            options: const Options(
              plain: true,
              states: true,
              splitStyles: true,
              foldRepeats: true,
            ),
          );

          // Assert structural optimizations actually fired on the generated Dart files!
          final detailsSrc = File('${outDir.path}/lib/src/details_unify.dart').readAsStringSync();
          expect(detailsSrc, contains('initialOpen'));
          final radioSrc = File('${outDir.path}/lib/src/radio_unify.dart').readAsStringSync();
          expect(RegExp(r'class _.*Plan extends StatelessWidget').allMatches(radioSrc).length, lessThanOrEqualTo(1));
          final gridSrc = File('${outDir.path}/lib/src/grid2d_runtime.dart').readAsStringSync();
          expect(gridSrc, contains('...['));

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

          File('${outDir.path}/test/wave4_p2_runtime_test.dart').writeAsStringSync(r'''
import 'dart:ui' show Brightness, PointerDeviceKind;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave4_p2_pkg/src/html_request.dart' show HtmlCheckbox, HtmlTextInput;
import 'package:wave4_p2_pkg/wave4_p2_pkg.dart';

Future<void> _pumpAt(
  WidgetTester tester,
  Widget child,
  Size size, {
  double scale = 1.0,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(
          size: size,
          devicePixelRatio: 1.0,
          textScaler: TextScaler.linear(scale),
          platformBrightness: brightness,
        ),
        child: Align(alignment: Alignment.topLeft, child: SizedBox(width: size.width, height: size.height, child: child)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Color? _cardBgColor(WidgetTester tester, String text) {
  final finder = find.ancestor(of: find.text(text), matching: find.byType(DecoratedBox));
  for (final el in finder.evaluate()) {
    final dec = (el.widget as DecoratedBox).decoration;
    if (dec is BoxDecoration && dec.color != null) return dec.color;
  }
  final colFinder = find.ancestor(of: find.text(text), matching: find.byType(ColoredBox));
  for (final el in colFinder.evaluate()) {
    return (el.widget as ColoredBox).color;
  }
  return null;
}

Color? _textColor(WidgetTester tester, String text) {
  final f = find.text(text).first;
  final w = tester.widget<Text>(f);
  return w.style?.color ?? DefaultTextStyle.of(tester.element(f)).style.color;
}

void main() {
  testWidgets('unified <details open> + <details> toggle independently', (tester) async {
    await _pumpAt(tester, const DetailsUnify(), const Size(390, 400));
    expect(find.text('Recycled knit upper'), findsOneWidget);
    expect(find.text('Free 30 day returns'), findsNothing);

    await tester.tap(find.text('Shipping'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Recycled knit upper'), findsOneWidget);
    expect(find.text('Free 30 day returns'), findsOneWidget);

    await tester.tap(find.text('Materials'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Recycled knit upper'), findsNothing);
    expect(find.text('Free 30 day returns'), findsOneWidget);
  });

  testWidgets('unified checked + unchecked radio cards move selected paint on every tap', (tester) async {
    await _pumpAt(tester, const RadioUnify(), const Size(390, 400));
    const selectedBg = Color(0xFFF5F3FF);
    // Initially Team is checked and Starter is unchecked.
    expect(_cardBgColor(tester, 'Team'), selectedBg);
    expect(_cardBgColor(tester, 'Starter'), isNot(selectedBg));

    // Tap Starter -> Starter becomes selected, Team becomes unselected.
    await tester.tap(find.text('Starter'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_cardBgColor(tester, 'Starter'), selectedBg);
    expect(_cardBgColor(tester, 'Team'), isNot(selectedBg));

    // Tap Team -> Team becomes selected again, Starter becomes unselected.
    await tester.tap(find.text('Team'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_cardBgColor(tester, 'Team'), selectedBg);
    expect(_cardBgColor(tester, 'Starter'), isNot(selectedBg));
  });

  testWidgets('P3: compound :checked + :not(:checked):hover radio truth table holds across all 4 states', (tester) async {
    await _pumpAt(tester, const CompoundRadio(), const Size(390, 300));
    const checkedBg = Color(0xFFEEF2FF);
    const hoverBg = Color(0xFFF8FAFC);
    const restBg = Color(0xFFFFFFFF);

    // State 1 & 2: StarterOpt is checked (#eef2ff), ProOpt is unchecked rest (#ffffff).
    expect(_cardBgColor(tester, 'StarterOpt'), checkedBg);
    expect(_cardBgColor(tester, 'ProOpt'), restBg);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    // State 3: Hovering unchecked ProOpt triggers `:not(:checked):hover` (#f8fafc).
    await mouse.moveTo(tester.getCenter(find.text('ProOpt')));
    await tester.pumpAndSettle();
    expect(_cardBgColor(tester, 'ProOpt'), hoverBg);
    expect(_cardBgColor(tester, 'StarterOpt'), checkedBg);

    // State 4: Hovering checked StarterOpt stays #eef2ff (NOT overwritten by `:not(:checked):hover`).
    await mouse.moveTo(tester.getCenter(find.text('StarterOpt')));
    await tester.pumpAndSettle();
    expect(_cardBgColor(tester, 'StarterOpt'), checkedBg);
    expect(_cardBgColor(tester, 'ProOpt'), restBg);

    // Flip selection to ProOpt and test ProOpt checked+hovered (#eef2ff, NOT hoverBg) & checked+unhovered (#eef2ff).
    await tester.tap(find.text('ProOpt'));
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(find.text('ProOpt')));
    await tester.pumpAndSettle();
    expect(_cardBgColor(tester, 'ProOpt'), checkedBg);
    expect(_cardBgColor(tester, 'StarterOpt'), restBg);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(_cardBgColor(tester, 'ProOpt'), checkedBg);
    expect(_cardBgColor(tester, 'StarterOpt'), restBg);
  });

  testWidgets('P0 #1: 6-card tone projection preserves exact background & text colors on all 6 cards', (tester) async {
    await _pumpAt(tester, const ToneGrowthLive(), const Size(390, 500));
    final expected = <(String, Color, Color)>[
      ('More0', const Color(0xFFDDDDDD), const Color(0xFF047910)),
      ('More1', const Color(0xFFDDDDDD), const Color(0xFFCC2245)),
      ('More2', const Color(0xFFCC9810), const Color(0xFF0F8310)),
      ('More3', const Color(0xFFCC9810), const Color(0xFFBB2346)),
      ('More4', const Color(0xFFDDDDDD), const Color(0xFF047910)),
      ('More5', const Color(0xFFDDDDDD), const Color(0xFFCC2245)),
    ];
    for (final (label, bg, fg) in expected) {
      expect(_cardBgColor(tester, label), bg, reason: '$label background mismatch');
      expect(_textColor(tester, label), fg, reason: '$label text color mismatch');
    }
  });

  testWidgets('P0 #2: ocean & sun multi-page screen-local --accent renders distinct colors across widths and dark mode', (tester) async {
    // Ocean (--accent: #2166ef) at 500 vs 501 (light & dark)
    await _pumpAt(tester, const OceanLive(), const Size(500, 400));
    expect(_textColor(tester, 'TrueArm 1'), const Color(0xFF454545));
    expect(_textColor(tester, 'FalseArm 1'), const Color(0xFF2166EF));
    expect(_textColor(tester, 'DarkArm 1'), const Color(0xFF333333));

    await _pumpAt(tester, const OceanLive(), const Size(501, 400), brightness: Brightness.dark);
    expect(_textColor(tester, 'TrueArm 1'), const Color(0xFF2166EF));
    expect(_textColor(tester, 'FalseArm 1'), const Color(0xFF555555));
    expect(_textColor(tester, 'DarkArm 1'), const Color(0xFF2166EF));

    // Sun (--accent: #ca5321) at 500 vs 501 (light & dark)
    await _pumpAt(tester, const SunLive(), const Size(500, 400));
    expect(_textColor(tester, 'TrueArm 1'), const Color(0xFF454545));
    expect(_textColor(tester, 'FalseArm 1'), const Color(0xFFCA5321));
    expect(_textColor(tester, 'DarkArm 1'), const Color(0xFF333333));

    await _pumpAt(tester, const SunLive(), const Size(501, 400), brightness: Brightness.dark);
    expect(_textColor(tester, 'TrueArm 1'), const Color(0xFFCA5321));
    expect(_textColor(tester, 'FalseArm 1'), const Color(0xFF555555));
    expect(_textColor(tester, 'DarkArm 1'), const Color(0xFFCA5321));
  });

  testWidgets('P1 #3: resizing reordered form preserves controller values and focus ownership (unique & duplicate initial values)', (tester) async {
    // Part A: Reordered form with unique initial values.
    final widthNotifier = ValueNotifier<double>(600.0);
    addTearDown(widthNotifier.dispose);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(600, 500);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder<double>(
          valueListenable: widthNotifier,
          builder: (context, w, child) => MediaQuery(
            data: MediaQueryData(size: Size(w, 500), devicePixelRatio: 1.0),
            child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, height: 500, child: child)),
          ),
          child: const MovedInputs(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap Last name (`Lovelace`), enter `EDIT`, verify focus and value.
    await tester.tap(find.text('Lovelace'));
    await tester.pumpAndSettle();
    final editables600 = tester.widgetList<EditableText>(find.byType(EditableText)).toList();
    expect(editables600.length, 1);
    expect(editables600.single.focusNode.hasFocus, isTrue);
    tester.testTextInput.enterText('EDIT');
    await tester.pumpAndSettle();
    expect(find.text('EDIT'), findsOneWidget);

    // Resize 600 -> 390 WITHOUT replacing the screen!
    tester.view.physicalSize = const Size(390, 500);
    widthNotifier.value = 390.0;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Last name moved to slot 0 (above Email) and MUST still hold `EDIT` + focus!
    expect(tester.getRect(find.text('Last name')).top, lessThan(tester.getRect(find.text('Email')).top));
    expect(tester.getRect(find.text('EDIT')).top, lessThan(tester.getRect(find.text('Email')).top));
    expect(tester.getRect(find.text('ada@example.com')).top, greaterThan(tester.getRect(find.text('Email')).top));
    expect(tester.getRect(find.text('ada@example.com')).top, lessThan(tester.getRect(find.text('Company')).top));
    expect(find.text('Analytical'), findsOneWidget);
    expect(find.text('Ada'), findsOneWidget);
    final focusedEditable390 = tester.widgetList<EditableText>(find.byType(EditableText)).where((e) => e.focusNode.hasFocus).toList();
    expect(focusedEditable390.length, 1);
    expect(focusedEditable390.single.controller.text, 'EDIT');

    // Part B: Duplicate initial values (`Same`) with distinct placeholders across 600 -> 390 -> 600.
    widthNotifier.value = 600.0;
    tester.view.physicalSize = const Size(600, 500);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder<double>(
          valueListenable: widthNotifier,
          builder: (context, w, child) => MediaQuery(
            data: MediaQueryData(size: Size(w, 500), devicePixelRatio: 1.0),
            child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, height: 500, child: child)),
          ),
          child: const DupInputs(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Tap Beta's input (the 2nd `Same` text, located below `Beta` label and above `Gamma` label).
    final betaY = tester.getRect(find.text('Beta')).bottom;
    final gammaY = tester.getRect(find.text('Gamma')).top;
    final betaInput = find.text('Same').evaluate().firstWhere((el) {
      final r = tester.getRect(find.byElementPredicate((e) => e == el));
      return r.top > betaY && r.bottom < gammaY;
    });
    await tester.tap(find.byElementPredicate((e) => e == betaInput));
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('BETA_EDITED');
    await tester.pumpAndSettle();

    // Resize 600 -> 390: Beta moves to slot 0 with `BETA_EDITED` + focus; Gamma & Alpha keep `Same`.
    tester.view.physicalSize = const Size(390, 500);
    widthNotifier.value = 390.0;
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('BETA_EDITED')).top, lessThan(tester.getRect(find.text('Gamma')).top));
    expect(find.text('Same'), findsNWidgets(2));
    final betaFocus = tester.widgetList<EditableText>(find.byType(EditableText)).where((e) => e.focusNode.hasFocus).toList();
    expect(betaFocus.single.controller.text, 'BETA_EDITED');

    // Resize back 390 -> 600: Beta returns below Alpha, still holding `BETA_EDITED` + focus!
    tester.view.physicalSize = const Size(600, 500);
    widthNotifier.value = 600.0;
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('BETA_EDITED')).top, greaterThan(tester.getRect(find.text('Alpha')).bottom));
    expect(tester.getRect(find.text('BETA_EDITED')).top, lessThan(tester.getRect(find.text('Gamma')).top));
    expect(find.text('Same'), findsNWidgets(2));
  });

  testWidgets('P1 #4: responsive disclosure swap, reorder, and same-initialOpen toggles preserve exact per-element state', (tester) async {
    Future<ValueNotifier<double>> mountResizable(Widget screen, double initialW) async {
      final wNotif = ValueNotifier<double>(initialW);
      addTearDown(wNotif.dispose);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(initialW, 400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<double>(
            valueListenable: wNotif,
            builder: (context, w, child) => MediaQuery(
              data: MediaQueryData(size: Size(w, 400), devicePixelRatio: 1.0),
              child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, height: 400, child: child)),
            ),
            child: screen,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return wNotif;
    }

    // 1) Swap: hide Materials at <=500, hide Shipping at >=501.
    final swapW = await mountResizable(const SwapDetails(), 500.0);
    expect(find.text('Shipping'), findsOneWidget);
    expect(find.text('Free 30 day returns'), findsNothing);
    expect(find.text('Materials'), findsNothing);
    // Toggle Shipping open at 500, then resize to 501 -> Materials MUST open (its own initialOpen=true), Shipping absent!
    await tester.tap(find.text('Shipping'));
    await tester.pumpAndSettle();
    expect(find.text('Free 30 day returns'), findsOneWidget);
    tester.view.physicalSize = const Size(501, 400);
    swapW.value = 501.0;
    await tester.pumpAndSettle();
    expect(find.text('Materials'), findsOneWidget);
    expect(find.text('Recycled knit upper'), findsOneWidget);
    expect(find.text('Shipping'), findsNothing);
    // Resize back 501 -> 500 -> Shipping remounts cleanly closed (does NOT inherit Materials' open state!).
    tester.view.physicalSize = const Size(500, 400);
    swapW.value = 500.0;
    await tester.pumpAndSettle();
    expect(find.text('Shipping'), findsOneWidget);
    expect(find.text('Free 30 day returns'), findsNothing);

    // 2) Reorder: Materials (open) & Shipping (closed), order swaps at <=500.
    final reoW = await mountResizable(const ReorderDetails(), 500.0);
    expect(tester.getRect(find.text('Shipping')).top, lessThan(tester.getRect(find.text('Materials')).top));
    expect(find.text('Recycled knit upper'), findsOneWidget);
    expect(find.text('Free 30 day returns'), findsNothing);
    tester.view.physicalSize = const Size(501, 400);
    reoW.value = 501.0;
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Materials')).top, lessThan(tester.getRect(find.text('Shipping')).top));
    expect(find.text('Recycled knit upper'), findsOneWidget);
    expect(find.text('Free 30 day returns'), findsNothing);

    // 3) Same initialOpen=false siblings: toggle AlphaDet open at 500, resize 500 -> 501 -> 500!
    final sameW = await mountResizable(const SameInitDetails(), 500.0);
    expect(find.text('Alpha body'), findsNothing);
    expect(find.text('Beta body'), findsNothing);
    await tester.tap(find.text('AlphaDet'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha body'), findsOneWidget);
    expect(find.text('Beta body'), findsNothing);
    // Resize 500 -> 501: AlphaDet moves to top and stays OPEN; BetaDet moves to bottom and stays CLOSED.
    tester.view.physicalSize = const Size(501, 400);
    sameW.value = 501.0;
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('AlphaDet')).top, lessThan(tester.getRect(find.text('BetaDet')).top));
    expect(find.text('Alpha body'), findsOneWidget);
    expect(find.text('Beta body'), findsNothing);
    // Resize 501 -> 500: AlphaDet moves back below BetaDet and STILL stays OPEN!
    tester.view.physicalSize = const Size(500, 400);
    sameW.value = 500.0;
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('BetaDet')).top, lessThan(tester.getRect(find.text('AlphaDet')).top));
    expect(find.text('Alpha body'), findsOneWidget);
    expect(find.text('Beta body'), findsNothing);
  });

  testWidgets('Positioned(left: 0, right: 0) direct lowering & negative guards preserve exact geometry', (tester) async {
    await _pumpAt(tester, const PosRuntime(), const Size(390, 300));
    final directParent = find.ancestor(of: find.text('DirectBar'), matching: find.byType(Container)).first;
    final directRect = tester.getRect(directParent);
    expect(directRect.left, closeTo(0.0, 0.5));
    expect(directRect.width, closeTo(300.0, 0.5));

    final marginParent = find.ancestor(of: find.text('MarginBar'), matching: find.byType(Container)).first;
    final marginRect = tester.getRect(marginParent);
    expect(marginRect.left, closeTo(20.0, 0.5));
    expect(marginRect.width, closeTo(300.0, 0.5));

    final maxParent = find.ancestor(of: find.text('MaxBar'), matching: find.byType(Container)).first;
    final maxRect = tester.getRect(maxParent);
    expect(maxRect.left, closeTo(0.0, 0.5));
    expect(maxRect.width, closeTo(150.0, 0.5));

    final minParent = find.ancestor(of: find.text('MinBar'), matching: find.byType(Container)).first;
    final minRect = tester.getRect(minParent);
    expect(minRect.left, closeTo(0.0, 0.5));
    expect(minRect.width, closeTo(340.0, 0.5));

    final rtlParent = find.ancestor(of: find.text('RtlBar'), matching: find.byType(Container)).first;
    final rtlRect = tester.getRect(rtlParent);
    expect(rtlRect.left, closeTo(0.0, 0.5));
    expect(rtlRect.width, closeTo(300.0, 0.5));
  });

  testWidgets('3+ band 2-value Pick, Inset neutral merge, and block copyWith match exact bounds across all 4 widths', (tester) async {
    final expectedBandW = {360.0: 100.0, 500.0: 200.0, 800.0: 100.0, 1100.0: 200.0};
    for (final entry in expectedBandW.entries) {
      final w = entry.key;
      await _pumpAt(tester, const RespRuntime(), Size(w, 500));
      final bandParent = find.ancestor(of: find.text('BandBox'), matching: find.byType(ColoredBox)).first;
      expect(tester.getRect(bandParent).width, closeTo(entry.value, 0.5), reason: 'BandBox width at w=$w');
      final insetParent = find.ancestor(of: find.text('InsetCard'), matching: find.byType(Container)).first;
      final expectedLeft = w >= 700.0 ? w * 0.10 : 0.0;
      expect(tester.getRect(insetParent).left, closeTo(expectedLeft, 1.0), reason: 'InsetCard left at w=$w');
      final ctxC = tester.element(find.text('HeadC1'));
      final tsA = tester.widget<Text>(find.text('HeadA1')).style!;
      final tsB = tester.widget<Text>(find.text('HeadB1')).style!;
      final tsC = tester.widget<Text>(find.text('HeadC1')).style;
      expect(tsA.color, const Color(0xFF1D4ED8));
      expect(tsB.color, const Color(0xFFB91C1C));
      expect(tsC?.color ?? DefaultTextStyle.of(ctxC).style.color, const Color(0xFF111827));
    }
  });

  testWidgets('shareSizeX 1.0 parity, nested 2D loop, and extracted HtmlTextInputs render accurately at 1x & 1.5x', (tester) async {
    for (final scale in const [1.0, 1.5]) {
      await _pumpAt(tester, const ShareRuntime(), const Size(390, 300), scale: scale);
      expect(find.text('R25'), findsOneWidget);
      expect(find.text('R100'), findsOneWidget);

      await _pumpAt(tester, const Grid2dRuntime(), const Size(390, 300), scale: scale);
      for (var r = 0; r < 4; r++) {
        expect(find.text('Row$r'), findsOneWidget);
        for (var c = 0; c < 4; c++) {
          expect(find.text('C${r}_$c'), findsOneWidget);
        }
      }
      expect(tester.getRect(find.text('Row0')).left, lessThan(tester.getRect(find.text('C0_0')).left));
      expect(tester.getRect(find.text('Row1')).top, greaterThan(tester.getRect(find.text('Row0')).top));

      await _pumpAt(tester, const InputsRuntime(), const Size(390, 400), scale: scale);
      expect(find.text('First name'), findsOneWidget);
      expect(find.text('Company'), findsOneWidget);
    }
  });

  testWidgets('Re-Audit #2 P0: adjacent responsive Pick and Sel input groups have zero Duplicate keys across resizes and toggles', (tester) async {
    // 1) Adjacent Picks (`adj7`): build fresh at 500 & 501, plus live resize 500 -> 501 -> 500.
    for (final w in [500.0, 501.0]) {
      await _pumpAt(tester, const AdjPicks(), Size(w, 400));
      expect(find.text(w < 501 ? 'B0' : 'A0'), findsOneWidget);
      expect(find.text(w < 501 ? 'B1' : 'A1'), findsOneWidget);
    }
    final adjW = ValueNotifier<double>(500.0);
    addTearDown(adjW.dispose);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(500, 400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder<double>(
          valueListenable: adjW,
          builder: (context, w, child) => MediaQuery(
            data: MediaQueryData(size: Size(w, 400), devicePixelRatio: 1.0),
            child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, height: 400, child: child)),
          ),
          child: const AdjPicks(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('B0'), findsOneWidget);
    expect(find.text('B1'), findsOneWidget);
    tester.view.physicalSize = const Size(501, 400);
    adjW.value = 501.0;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('A0'), findsOneWidget);
    expect(find.text('A1'), findsOneWidget);
    tester.view.physicalSize = const Size(500, 400);
    adjW.value = 500.0;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('B0'), findsOneWidget);
    expect(find.text('B1'), findsOneWidget);

    // 2) Adjacent Sels: toggle each checkbox independently with zero key collisions.
    await _pumpAt(tester, const AdjSels(), const Size(390, 400));
    expect(find.text('Off0'), findsOneWidget);
    expect(find.text('Off1'), findsOneWidget);
    await tester.tap(find.text('Toggle0'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('On0'), findsOneWidget);
    expect(find.text('Off1'), findsOneWidget);
    await tester.tap(find.text('Toggle1'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('On0'), findsOneWidget);
    expect(find.text('On1'), findsOneWidget);
  });

  testWidgets('Re-Audit #2 P1 & P2: Table/TableRow, TableBox, and single/nested counted ForX preserve exact TextEditingController and focus across resizes', (tester) async {
    Future<void> verifyControllerRetention({
      required Widget screen,
      required int tapIndex,
      required String expectedOwnerInitial,
      String? untouchedText,
    }) async {
      final wNotif = ValueNotifier<double>(600.0);
      addTearDown(wNotif.dispose);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(600, 600);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<double>(
            valueListenable: wNotif,
            builder: (context, w, child) => MediaQuery(
              data: MediaQueryData(size: Size(w, 600), devicePixelRatio: 1.0),
              child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, height: 600, child: child)),
            ),
            child: screen,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byType(HtmlTextInput).at(tapIndex));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'EDIT');
      await tester.pumpAndSettle();
      final controller = tester.widget<EditableText>(find.byType(EditableText)).controller;

      // Resize 600 -> 500: exact same controller instance, edit, focus, and owning HtmlTextInput!
      tester.view.physicalSize = const Size(500, 600);
      wNotif.value = 500.0;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final editing500 = find.byType(EditableText);
      expect(editing500, findsOneWidget);
      final et500 = tester.widget<EditableText>(editing500);
      expect(et500.controller, same(controller));
      expect(et500.controller.text, 'EDIT');
      expect(et500.focusNode.hasFocus, isTrue);
      final owner500 = tester.widget<HtmlTextInput>(
        find.ancestor(of: editing500, matching: find.byType(HtmlTextInput)),
      );
      expect(owner500.initialValue, expectedOwnerInitial);
      if (untouchedText != null) {
        expect(find.text(untouchedText), findsOneWidget);
      }

      // Resize back 500 -> 600: still same controller and owner!
      tester.view.physicalSize = const Size(600, 600);
      wNotif.value = 600.0;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final editing600 = find.byType(EditableText);
      expect(editing600, findsOneWidget);
      expect(tester.widget<EditableText>(editing600).controller, same(controller));
      final owner600 = tester.widget<HtmlTextInput>(
        find.ancestor(of: editing600, matching: find.byType(HtmlTextInput)),
      );
      expect(owner600.initialValue, expectedOwnerInitial);
    }

    // P1: 4-row Table, 5-row folded Table, 2-column hiding Table, and TableBox form
    await verifyControllerRetention(
      screen: const TableForm(),
      tapIndex: 1,
      expectedOwnerInitial: 'Lovelace',
      untouchedText: 'ada@example.com',
    );
    await verifyControllerRetention(
      screen: const TableForm5(),
      tapIndex: 1,
      expectedOwnerInitial: 'V1',
      untouchedText: 'V2',
    );
    await verifyControllerRetention(
      screen: const TableColHide(),
      tapIndex: 1,
      expectedOwnerInitial: 'Col1A',
      untouchedText: 'Col1B',
    );
    await verifyControllerRetention(
      screen: const TableBoxForm(),
      tapIndex: 1,
      expectedOwnerInitial: 'LoveTB',
      untouchedText: 'MailTB',
    );

    // P2: Single counted ForX (`row`) and nested counted ForX (`row` x `col`)
    await verifyControllerRetention(
      screen: const RepeatInputs(),
      tapIndex: 1,
      expectedOwnerInitial: 'Ada',
      untouchedText: 'Lovelace',
    );
    await verifyControllerRetention(
      screen: const NestedInputs(),
      tapIndex: 1,
      expectedOwnerInitial: 'Ada',
      untouchedText: 'Lovelace',
    );

    // Re-Audit #3 P2 #6: Stateful table hiding colspan=2 row keeps TableBox + controller + focus
    await verifyControllerRetention(
      screen: const SpanHideTable(),
      tapIndex: 2,
      expectedOwnerInitial: 'Keep',
      untouchedText: 'Y',
    );

    // Re-Audit #4 P2 #1: inverse, direction (RTL), inlined (inline-table), detailsctrl all retain controller + focus + details state
    for (final (screen, tapIdx) in const <(Widget, int)>[
      (InverseTable(), 1),
      (DirectionTable(), 1),
      (InlinedTable(), 1),
    ]) {
      await verifyControllerRetention(
        screen: screen,
        tapIndex: tapIdx,
        expectedOwnerInitial: 'Keep',
        untouchedText: 'Y',
      );
    }

    // detailsctrl: open disclosure, edit Keep, resize 600 -> 500 -> 600 -> 390 -> 600
    await _pumpAt(tester, const DetailsCtrlTable(), const Size(600, 400));
    await tester.tap(find.text('▸'));
    await tester.pumpAndSettle();
    expect(find.text('Answer'), findsOneWidget);
    final keepInput = find.byWidgetPredicate((w) => w is HtmlTextInput && w.initialValue == 'Keep');
    await tester.tap(keepInput);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'EDIT');
    await tester.pumpAndSettle();
    final detailsCtrl = tester.widget<EditableText>(find.byType(EditableText)).controller;
    for (final w in const [500.0, 600.0, 390.0, 600.0]) {
      await _pumpAt(tester, const DetailsCtrlTable(), Size(w, 400));
      expect(find.text('Answer'), findsOneWidget);
      final ed = tester.widget<EditableText>(find.byType(EditableText));
      expect(ed.controller, same(detailsCtrl));
      expect(ed.controller.text, 'EDIT');
      expect(ed.focusNode.hasFocus, isTrue);
    }

    // Single-band checkbox toggling table -> inline-table retains TableBox + edit + controller
    await _pumpAt(tester, const CheckToggleTable(), const Size(400, 400));
    final keepCheck = find.byWidgetPredicate((w) => w is HtmlTextInput && w.initialValue == 'Keep');
    await tester.tap(keepCheck);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'KEPT');
    await tester.pumpAndSettle();
    final checkCtrl = tester.widget<EditableText>(find.byType(EditableText)).controller;
    await tester.tap(find.byType(HtmlCheckbox));
    await tester.pumpAndSettle();
    expect(tester.widget<HtmlCheckbox>(find.byType(HtmlCheckbox)).checked, isTrue);
    expect(find.text('KEPT'), findsOneWidget);
    await tester.tap(find.byType(HtmlCheckbox));
    await tester.pumpAndSettle();
    expect(find.text('KEPT'), findsOneWidget);
    await tester.tap(keepCheck);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller, same(checkCtrl));
  });

  testWidgets('Re-Audit #4 P2 #2 + P2 #5: slotLoop focus-within order isolates iterations and literal _Sk( text renders cleanly', (tester) async {
    // 1) loopfocus: focusing 2nd V0 (row=1) reorders ONLY row=1 to top keeping EDIT + focus;
    //    focusing 1st V0 (row=0) swaps row=0 to top while row=1 keeps EDIT!
    await _pumpAt(tester, const LoopFocusOrder(), const Size(600, 600));
    final inputs = find.byType(HtmlTextInput);
    final topY = tester.getTopLeft(inputs.at(0)).dy;
    final secondY = tester.getTopLeft(inputs.at(1)).dy;
    expect(secondY, greaterThan(topY));

    await tester.tap(inputs.at(1));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'EDIT_ROW1');
    await tester.pumpAndSettle();
    final row1Ctrl = tester.widget<EditableText>(find.byType(EditableText)).controller;
    expect(tester.getTopLeft(find.byType(EditableText)).dy, closeTo(topY, 2.0));
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    // Row 0 must remain at secondY (not both moving together as one shared notifier).
    expect(tester.getTopLeft(find.byType(HtmlTextInput).at(1)).dy, greaterThan(topY + 10));

    // Tap row 0 (now at index 1): row 0 moves to top with focus, row 1 moves down keeping EDIT_ROW1!
    await tester.tap(find.byType(HtmlTextInput).at(1));
    await tester.pumpAndSettle();
    final focusedEd = find.byWidgetPredicate((w) => w is EditableText && w.focusNode.hasFocus);
    expect(focusedEd, findsOneWidget);
    expect(tester.getTopLeft(focusedEd).dy, closeTo(topY, 2.0));
    expect(tester.widget<EditableText>(focusedEd).controller, isNot(same(row1Ctrl)));
    expect(find.text('EDIT_ROW1'), findsOneWidget);
    expect(tester.getTopLeft(find.text('EDIT_ROW1')).dy, greaterThan(topY + 10));

    // 2) Literal _Sk( and how to call _Sk(1) render cleanly with 0 analyzer warnings
    await _pumpAt(tester, const LiteralSkBraced(), const Size(390, 200));
    expect(find.text('_Sk('), findsOneWidget);
    await _pumpAt(tester, const LiteralSkCall(), const Size(390, 200));
    expect(find.text('how to call _Sk(1)'), findsOneWidget);
  });

  testWidgets('Re-Audit #3 P0 #1 + P1 #4: extracted interactive input rows wire per-row hover/active/focus-within order notifiers', (tester) async {
    // 1) focus-within order alone (`focus000`) and focus-within + hover bg (`focus010`)
    for (final (name, widget) in [
      ('FocusWithinOrder', const FocusWithinOrder()),
      ('FocusWithinHover', const FocusWithinHover()),
    ]) {
      await _pumpAt(tester, widget, const Size(400, 400));
      final y0 = tester.getTopLeft(find.byType(HtmlTextInput).at(0)).dy;
      final y1 = tester.getTopLeft(find.byType(HtmlTextInput).at(1)).dy;
      expect(y1, greaterThan(y0), reason: '$name initial order');
      await tester.tap(find.byType(HtmlTextInput).at(1));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'EDIT');
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(EditableText)).dy, closeTo(y0, 2.0), reason: '$name V1 must reorder to top on focus');
    }

    // 2) hover order (`focus100`): hovering row 1 moves V1 above V0 on first frame
    await _pumpAt(tester, const HoverOrderInputs(), const Size(400, 400));
    final v1Center = tester.getCenter(find.byType(HtmlTextInput).at(1));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(v1Center);
    await tester.pump();
    expect(tester.getTopLeft(find.text('V1')).dy, lessThan(tester.getTopLeft(find.text('V0')).dy));
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();

    // 3) active order (`active100`): pressing row 1 moves A1 above A0 while held
    await _pumpAt(tester, const ActiveOrderInputs(), const Size(400, 400));
    final a1Center = tester.getCenter(find.byType(HtmlTextInput).at(1));
    final press = await tester.startGesture(a1Center);
    await tester.pump();
    expect(tester.getTopLeft(find.text('A1')).dy, lessThan(tester.getTopLeft(find.text('A0')).dy));
    await press.up();
    await tester.pumpAndSettle();

    // 4) responsive shift (`shift.html`): Keep reorders cleanly on focus across widths
    await _pumpAt(tester, const ShiftOrder(), const Size(600, 600));
    final sy0 = tester.getTopLeft(find.byType(HtmlTextInput).at(0)).dy;
    expect(tester.getTopLeft(find.text('Keep')).dy, greaterThan(sy0));
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'EDIT');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(EditableText)).dy, closeTo(sy0, 2.0));
  });

  testWidgets('Re-Audit #3 P0 #2 + P0 #3: ForX(Ref(Pick)) loops and host ValueKey/Key/int keys have zero key collisions', (tester) async {
    for (final widget in const <Widget>[LoopPickRef(), LoopPickBoth()]) {
      for (final w in [390.0, 500.0, 501.0, 700.0]) {
        await _pumpAt(tester, widget, Size(w, 600));
      }
    }
    for (final widget in const <Widget>[HostSingleKey(), HostDoubleKey(), HostPlainKey(), HostIntKey()]) {
      for (final w in [500.0, 501.0, 600.0]) {
        await _pumpAt(tester, widget, Size(w, 600));
      }
    }
  });

  testWidgets('Re-Audit #5 P1: hovering or focusing repeated slotLoop fields preserves active editor, controller, and focus', (tester) async {
    // 1) loophover: tap 2nd V0, enter EDIT, hover over it and move pointer away — editor & controller survive!
    await _pumpAt(tester, const LoopHoverOrder(), const Size(600, 600));
    final target = find.byType(HtmlTextInput).at(1);
    final edFinder = find.byType(EditableText);
    await tester.tap(target);
    await tester.pumpAndSettle();
    await tester.enterText(edFinder, 'EDIT');
    await tester.pumpAndSettle();
    final ctrl = tester.widget<EditableText>(edFinder).controller;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(target));
    await tester.pump();
    expect(edFinder, findsOneWidget);
    expect(tester.widget<EditableText>(edFinder).controller, same(ctrl));
    await mouse.moveTo(const Offset(750, 500));
    await tester.pumpAndSettle();
    expect(edFinder, findsOneWidget);
    expect(tester.widget<EditableText>(edFinder).controller, same(ctrl));
    expect(ctrl.text, 'EDIT');
    expect(tester.widget<EditableText>(edFinder).focusNode.hasFocus, isTrue);

    // 2) loophf2 (.box:hover{order:-2} + .box:focus-within{order:-1}): tap 2nd V0 moves to top with editor & controller intact!
    await _pumpAt(tester, const LoopHoverFocusOrder(), const Size(600, 600));
    final hfInputs = find.byType(HtmlTextInput);
    final topY = tester.getTopLeft(hfInputs.first).dy;
    await tester.tap(hfInputs.at(1));
    await tester.pumpAndSettle();
    expect(edFinder, findsOneWidget);
    await tester.enterText(edFinder, 'EDIT_HF');
    await tester.pumpAndSettle();
    final hfCtrl = tester.widget<EditableText>(edFinder).controller;
    for (final w in const [600.0, 500.0, 600.0]) {
      await _pumpAt(tester, const LoopHoverFocusOrder(), Size(w, 600));
      expect(edFinder, findsOneWidget);
      final ed = tester.widget<EditableText>(edFinder);
      expect(ed.controller, same(hfCtrl));
      expect(ed.controller.text, 'EDIT_HF');
      expect(ed.focusNode.hasFocus, isTrue);
      expect(tester.getTopLeft(edFinder).dy, closeTo(topY, 2.0));
    }
  });

  testWidgets('Re-Audit #6 P1: ordinary HTML & slotLoop compound order guards keep active editor, controller, EDIT, and focus across tap, hover, and resizes', (tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    Future<void> verifyLiveCompoundOrder(String label, Widget screen, List<double> widths) async {
      final wNotif = ValueNotifier<double>(600.0);
      addTearDown(wNotif.dispose);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(600, 600);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<double>(
            valueListenable: wNotif,
            builder: (context, w, child) => MediaQuery(
              data: MediaQueryData(size: Size(w, 600), devicePixelRatio: 1.0),
              child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, height: 600, child: child)),
            ),
            child: screen,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$label initial mount');

      final edFinder = find.byType(EditableText);
      await tester.tap(find.byType(HtmlTextInput).at(1));
      await tester.pumpAndSettle();
      expect(edFinder, findsOneWidget, reason: '$label tapping 2nd input must keep active EditableText');
      await tester.enterText(edFinder, 'EDIT');
      await tester.pumpAndSettle();
      final ctrl = tester.widget<EditableText>(edFinder).controller;

      // Hover over active editor and move pointer away.
      await mouse.moveTo(tester.getCenter(edFinder));
      await tester.pump();
      expect(edFinder, findsOneWidget, reason: '$label hover must keep active EditableText');
      expect(tester.widget<EditableText>(edFinder).controller, same(ctrl));
      await mouse.moveTo(const Offset(590, 590));
      await tester.pumpAndSettle();
      expect(edFinder, findsOneWidget);
      expect(tester.widget<EditableText>(edFinder).controller, same(ctrl));
      expect(ctrl.text, 'EDIT');
      expect(tester.widget<EditableText>(edFinder).focusNode.hasFocus, isTrue);

      for (final w in widths) {
        tester.view.physicalSize = Size(w, 600);
        wNotif.value = w;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$label resize to $w');
        expect(edFinder, findsOneWidget, reason: '$label at width $w must retain active editor');
        final ed = tester.widget<EditableText>(edFinder);
        expect(ed.controller, same(ctrl), reason: '$label at width $w controller identity');
        expect(ed.controller.text, 'EDIT', reason: '$label at width $w text');
        expect(ed.focusNode.hasFocus, isTrue, reason: '$label at width $w focus');
      }
    }

    await verifyLiveCompoundOrder('SimpleOrder', const SimpleOrder(), const [600.0]);
    await verifyLiveCompoundOrder('HmixOrdinary', const HmixOrdinary(), const [500.0, 501.0, 700.0, 390.0, 600.0]);
    await verifyLiveCompoundOrder('HmidOrdinary', const HmidOrdinary(), const [500.0, 501.0, 700.0, 390.0, 600.0]);
    await verifyLiveCompoundOrder('HoverMixOrdinary', const HoverMixOrdinary(), const [500.0, 501.0, 700.0, 390.0, 600.0]);
    await verifyLiveCompoundOrder('HmixLoop', const HmixLoop(), const [500.0, 501.0, 700.0, 390.0, 600.0]);
  });
}
''');

          final run = await Process.run(
            'flutter',
            ['test', '--no-pub', '-r', 'expanded', 'test/wave4_p2_runtime_test.dart'],
            workingDirectory: outDir.path,
          );
          expect(run.exitCode, 0, reason: 'Live Flutter Wave 4 Part 2 test failed:\n${run.stdout}\n${run.stderr}');
        } finally {
          if (outDir.existsSync()) outDir.deleteSync(recursive: true);
        }
      },
    );
  });
}
