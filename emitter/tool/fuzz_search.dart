/// Wave 25B standalone seeded/random fuzz search CLI with automatic minimal shrinking.
///
/// Usage:
///   dart run tool/fuzz_search.dart [--seed <int|random>] [--pages <N>]
///     [--widths 320,390,820] [--scales 1.0,1.3,1.5]
///     [--mode ir|html] [--live] [--shrink | --no-shrink] [--keep-temp]
///
/// Generates fresh randomized multi-feature IR/DOM pages (combining flex rows/cols,
/// CSS grids, tables, interactive states `:hover`/`:checked`/`<details>`/`<dialog>`,
/// media breakpoints, JSX-like repeated cards, typography, fixed heights, aspect
/// ratios, and sticky/scroll containers), runs:
///   1. `Emitter(..., options: Options(plain: true, verifyIr: true))`
///   2. `writePackage(..., options: Options(plain: true, verifyIr: true))`
///   3. `dart analyze --fatal-infos --fatal-warnings`
///   4. (with `--live`) `flutter test` across `widths × scales` with positive broken-row
///      and broken-column control assertions (`__control_row_overflow`, `__control_col_overflow`)
///
/// On any failure, automatically shrinks the failing page to a minimal reproducible
/// JSON or HTML fixture and prints the exact seed & minimal repro.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:h2f/h2f.dart';

import '../test/fuzz_search_support.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

String get _dart => Platform.resolvedExecutable;

Options _optionsFor(_CliConfig cfg) => Options(plain: true, verifyIr: true, layoutPolicy: cfg.layoutPolicy);

T _pick<T>(Random rng, List<T> items) => items[rng.nextInt(items.length)];

// ---------------------------------------------------------------------------
// CLI Arguments
// ---------------------------------------------------------------------------

class _CliConfig {
  const _CliConfig({
    required this.seed,
    required this.pages,
    required this.widths,
    required this.scales,
    required this.mode,
    required this.layoutPolicy,
    required this.live,
    required this.shrink,
    required this.keepTemp,
  });

  final int seed;
  final int pages;
  final List<double> widths;
  final List<double> scales;
  final String mode;
  final LayoutPolicy? layoutPolicy;
  final bool live;
  final bool shrink;
  final bool keepTemp;
}

void _printUsage() {
  stdout.writeln(
    'Usage: dart run tool/fuzz_search.dart [options]\n'
    '  --seed <int|random>          PRNG seed (decimal, 0x... hex, or "random"; default: \$H2F_FUZZ_SEED or random)\n'
    '  --pages <N>                  Number of pages to generate (default: 8)\n'
    '  --widths <csv>               Viewport widths for live test (default: 320,390,820)\n'
    '  --scales <csv>               Text scales for live test (default: 1.0,1.3,1.5)\n'
    '  --mode <ir|html>             Page generator mode (default: ir)\n'
    '  --layout-policy <pol>        Layout policy: chromeExact or responsive (default: env or chromeExact)\n'
    '  --live                       Run live flutter test across widths x scales with broken controls\n'
    '  --shrink                     Shrink failing page to minimal repro (default: enabled)\n'
    '  --no-shrink                  Disable automatic shrinking on failure\n'
    '  --keep-temp                  Preserve temporary working directory after completion\n'
    '  -h, --help                   Show this usage text',
  );
}

_CliConfig? _parseArgs(List<String> args) {
  String? seedRaw;
  var pages = 8;
  var widths = <double>[320, 390, 820];
  var scales = List<double>.of(defaultFuzzTextScales);
  var mode = 'ir';
  LayoutPolicy? layoutPolicy;
  var live = false;
  var shrink = true;
  var keepTemp = false;

  LayoutPolicy parsePolicyArg(String raw) {
    final parsed = LayoutPolicy.values.asNameMap()[raw.trim()];
    if (parsed == null) {
      throw FormatException(
        'Invalid --layout-policy "$raw": expected one of ${LayoutPolicy.values.map((p) => p.name).join(', ')}',
      );
    }
    return parsed;
  }

  String nextArg(int i, String flag) {
    if (i + 1 >= args.length) {
      throw FormatException('Missing value for $flag');
    }
    return args[i + 1];
  }

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    switch (arg) {
      case '-h' || '--help':
        _printUsage();
        return null;
      case '--seed':
        seedRaw = nextArg(i++, arg);
      case '--pages':
        pages = int.parse(nextArg(i++, arg));
        if (pages <= 0) throw const FormatException('--pages must be > 0');
      case '--widths':
        widths = [
          for (final part in nextArg(i++, arg).split(','))
            if (part.trim().isNotEmpty) double.parse(part.trim()),
        ];
        if (widths.isEmpty) throw const FormatException('--widths must not be empty');
      case '--scales':
        scales = [
          for (final part in nextArg(i++, arg).split(','))
            if (part.trim().isNotEmpty) double.parse(part.trim()),
        ];
        if (scales.isEmpty) throw const FormatException('--scales must not be empty');
      case '--mode':
        mode = nextArg(i++, arg).trim().toLowerCase();
        if (mode != 'ir' && mode != 'html') {
          throw FormatException('Invalid --mode "$mode": expected "ir" or "html"');
        }
      case '--layout-policy':
        layoutPolicy = parsePolicyArg(nextArg(i++, arg));
      case '--live':
        live = true;
      case '--shrink':
        shrink = true;
      case '--no-shrink':
        shrink = false;
      case '--keep-temp':
        keepTemp = true;
      default:
        if (arg.startsWith('--seed=')) {
          seedRaw = arg.substring('--seed='.length);
        } else if (arg.startsWith('--pages=')) {
          pages = int.parse(arg.substring('--pages='.length));
        } else if (arg.startsWith('--widths=')) {
          widths = [
            for (final part in arg.substring('--widths='.length).split(','))
              if (part.trim().isNotEmpty) double.parse(part.trim()),
          ];
        } else if (arg.startsWith('--scales=')) {
          scales = [
            for (final part in arg.substring('--scales='.length).split(','))
              if (part.trim().isNotEmpty) double.parse(part.trim()),
          ];
        } else if (arg.startsWith('--mode=')) {
          mode = arg.substring('--mode='.length).trim().toLowerCase();
        } else if (arg.startsWith('--layout-policy=')) {
          layoutPolicy = parsePolicyArg(arg.substring('--layout-policy='.length));
        } else {
          throw FormatException('Unknown argument: $arg');
        }
    }
  }

  final effectiveSeedRaw = seedRaw ?? Platform.environment[defaultFuzzSeedEnvKey]?.trim();
  final int seed;
  if (effectiveSeedRaw == null || effectiveSeedRaw.isEmpty) {
    seed = generateRandomFuzzSeed();
  } else {
    seed = parseFuzzSeedString(effectiveSeedRaw, sourceName: '--seed');
  }

  return _CliConfig(
    seed: seed,
    pages: pages,
    widths: widths,
    scales: scales,
    mode: mode,
    layoutPolicy: layoutPolicy,
    live: live,
    shrink: shrink,
    keepTemp: keepTemp,
  );
}

// ---------------------------------------------------------------------------
// Multi-Feature Randomized IR Page Generator
// ---------------------------------------------------------------------------

Map<String, dynamic> _el(
  String tag, {
  required String id,
  String? name,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  Map<String, dynamic>? states,
  Map<String, dynamic>? component,
  List<Map<String, dynamic>>? ranges,
  String? svg,
  List<dynamic>? kids,
}) => <String, dynamic>{
  'id': id,
  'tag': tag,
  if (name != null) 'name': name,
  if (attrs != null && attrs.isNotEmpty) 'attrs': attrs,
  'style': <String, dynamic>{'display': 'block', 'box-sizing': 'border-box', ...?style},
  if (text != null && text.isNotEmpty) 'text': text,
  if (states != null && states.isNotEmpty) 'states': states,
  if (component != null && component.isNotEmpty) 'component': component,
  if (ranges != null && ranges.isNotEmpty) 'ranges': ranges,
  if (svg != null) 'svg': svg,
  if (kids != null)
    'children': <dynamic>[
      for (final k in kids) k is String ? <String, dynamic>{'text': k} : k,
    ],
};

String _svgBadge(String fill) =>
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">'
    '<rect x="2" y="2" width="20" height="20" rx="5" fill="$fill"/>'
    '</svg>';

Map<String, dynamic> _buildIrPageJson(
  Map<String, dynamic> root, {
  int width = 390,
  int height = 844,
  Map<String, String>? tokens,
  Map<String, String>? darkTokens,
  Map<String, List<String>>? openers,
  Map<String, List<String>>? closers,
}) {
  final stateIndex = <String, Set<String>>{};
  void scan(Object? node) {
    if (node is! Map) return;
    final nid = node['id'] as String?;
    final st = node['states'] as Map?;
    if (nid != null && st != null) {
      for (final k in st.keys) {
        (stateIndex['$k'] ??= <String>{}).add(nid);
      }
    }
    for (final r in (node['ranges'] as List? ?? const [])) {
      if (r is Map && nid != null && r['states'] is Map) {
        for (final k in (r['states'] as Map).keys) {
          (stateIndex['$k'] ??= <String>{}).add(nid);
        }
      }
    }
    for (final c in (node['children'] as List? ?? const [])) {
      scan(c);
    }
  }

  scan(root);
  return <String, dynamic>{
    'format': 'h2f.page/2',
    'viewport': <String, dynamic>{'width': width, 'height': height},
    'fonts': const <Object>[],
    if (tokens != null && tokens.isNotEmpty) 'tokens': tokens,
    if (darkTokens != null && darkTokens.isNotEmpty) 'darkTokens': darkTokens,
    if (stateIndex.isNotEmpty)
      'stateIndex': <String, dynamic>{for (final e in stateIndex.entries) e.key: e.value.toList()},
    if (openers != null && openers.isNotEmpty) 'openers': openers,
    if (closers != null && closers.isNotEmpty) 'closers': closers,
    'root': root,
  };
}

/// Generates one fresh randomized multi-feature IR `page.json` combining flex rows/cols,
/// grids, tables, `:hover`/`:checked`/`<details>`/`<dialog>`, media breakpoints, JSX-like
/// repeated cards, typography, fixed heights, aspect ratios, and sticky/scroll sections.
Map<String, dynamic> generateFuzzIrPage(int idx, Random rng) {
  const accents = ['rgb(37, 99, 235)', 'rgb(15, 118, 110)', 'rgb(124, 58, 237)', 'rgb(180, 83, 9)', 'rgb(190, 18, 60)'];
  const hexAccents = ['#2563eb', '#0f766e', '#7c3aed', '#b45309', '#be123c'];
  const surfaces = ['rgb(248, 250, 252)', 'rgb(241, 245, 249)', 'rgb(239, 246, 255)', 'rgb(240, 253, 244)'];
  const labels = [
    'EXPRESS CHECKOUT',
    'Settlement Desk',
    'Instant Settlement',
    'Verified Tier',
    'Active Workspace',
    'Global Clearing',
  ];
  const cjk = ['即時決済', '東京デスク', '香港クリアリング'];

  final accentIdx = rng.nextInt(accents.length);
  final accent = accents[accentIdx];
  final accentHex = hexAccents[accentIdx];
  final surface = _pick(rng, surfaces);
  final gap = _pick(rng, const [6, 8, 10, 12]);
  final fs = _pick(rng, const [13, 14, 15, 16]);
  final fw = _pick(rng, const ['500', '600', '700']);
  final rowH = _pick(rng, const [44, 48, 56]);
  final cardH = _pick(rng, const [120, 136, 152]);
  final gridCols = _pick(rng, const [2, 3]);
  final ratio = _pick(rng, const ['16 / 9', '4 / 3', '3 / 2']);
  final fixedTable = rng.nextBool();
  final openers = <String, List<String>>{};
  final closers = <String, List<String>>{};

  final sections = <Map<String, dynamic>>[];

  // 1. Sticky top header bar with fixed height + truncated title + hover badge.
  final stickyBtnId = 'p${idx}_sticky_btn';
  sections.add(
    _el(
      'header',
      id: 'p${idx}_sticky_hdr',
      style: {
        'position': 'sticky',
        'top': '0px',
        'display': 'flex',
        'flex-direction': 'row',
        'align-items': 'center',
        'justify-content': 'space-between',
        'column-gap': '${gap}px',
        'height': '${rowH}px',
        'padding-left': '12px',
        'padding-right': '12px',
        'background-color': 'rgb(255, 255, 255)',
        'border-bottom-width': '1px',
        'border-bottom-style': 'solid',
        'border-bottom-color': 'rgb(226, 232, 240)',
      },
      kids: [
        _el(
          'div',
          id: 'p${idx}_hdr_title',
          style: const {
            'display': 'block',
            'min-width': '0px',
            'flex-grow': '1',
            'flex-shrink': '1',
            'overflow-x': 'hidden',
            'overflow-y': 'hidden',
            'text-overflow': 'ellipsis',
            'white-space': 'nowrap',
          },
          text: {
            'font-size': '${fs}px',
            'line-height': '${(fs * 1.4).round()}px',
            'font-weight': fw,
            'color': 'rgb(15, 23, 42)',
          },
          kids: ['Fuzz #$idx ${_pick(rng, labels)} ${_pick(rng, cjk)}'],
        ),
        _el(
          'button',
          id: stickyBtnId,
          style: {
            'display': 'inline-flex',
            'align-items': 'center',
            'flex-shrink': '0',
            'padding-top': '4px',
            'padding-bottom': '4px',
            'padding-left': '10px',
            'padding-right': '10px',
            'border-top-left-radius': '999px',
            'border-top-right-radius': '999px',
            'border-bottom-left-radius': '999px',
            'border-bottom-right-radius': '999px',
            'background-color': accent,
            'white-space': 'nowrap',
          },
          states: {
            '$stickyBtnId:hover': {
              'style': {'background-color': 'rgb(15, 23, 42)'},
            },
          },
          text: const {'font-size': '12px', 'line-height': '16px', 'font-weight': '700', 'color': 'rgb(255, 255, 255)'},
          kids: ['LIVE'],
        ),
      ],
    ),
  );

  // 2. Responsive flex row/column + typography + media breakpoints.
  sections.add(
    _el(
      'section',
      id: 'p${idx}_flex_resp',
      style: {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '${gap}px',
        'column-gap': '${gap}px',
        'padding-top': '10px',
        'padding-bottom': '10px',
        'padding-left': '12px',
        'padding-right': '12px',
        'background-color': 'rgb(255, 255, 255)',
        'border-top-left-radius': '10px',
        'border-top-right-radius': '10px',
        'border-bottom-left-radius': '10px',
        'border-bottom-right-radius': '10px',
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
      },
      ranges: const [
        {
          'min': 0,
          'max': 639,
          'style': {'flex-direction': 'column', 'align-items': 'stretch'},
        },
        {
          'min': 640,
          'style': {'flex-direction': 'row', 'align-items': 'center', 'justify-content': 'space-between'},
        },
      ],
      kids: [
        _el(
          'div',
          id: 'p${idx}_typo_block',
          style: const {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '4px',
            'min-width': '0px',
            'flex-grow': '1',
            'flex-shrink': '1',
          },
          kids: [
            _el(
              'h2',
              id: 'p${idx}_h2',
              text: {
                'font-size': '${fs + 2}px',
                'line-height': '${((fs + 2) * 1.35).round()}px',
                'font-weight': '700',
                'letter-spacing': '0.6px',
                'text-transform': 'uppercase',
                'color': 'rgb(15, 23, 42)',
              },
              kids: ['${_pick(rng, labels)} Overview #$idx'],
            ),
            _el(
              'p',
              id: 'p${idx}_sub',
              text: {
                'font-size': '${fs - 1}px',
                'line-height': '${((fs - 1) * 1.45).round()}px',
                'color': 'rgb(71, 85, 105)',
              },
              kids: ['Multi-scale typography check with ${_pick(rng, cjk)} and wrapping prose.'],
            ),
          ],
        ),
        _el(
          'div',
          id: 'p${idx}_wrap_chips',
          style: const {
            'display': 'flex',
            'flex-direction': 'row',
            'flex-wrap': 'wrap',
            'column-gap': '6px',
            'row-gap': '6px',
          },
          kids: [
            for (var c = 0; c < 3; c++)
              _el(
                'span',
                id: 'p${idx}_chip_$c',
                style: const {
                  'display': 'inline-flex',
                  'padding-top': '3px',
                  'padding-bottom': '3px',
                  'padding-left': '8px',
                  'padding-right': '8px',
                  'background-color': 'rgb(241, 245, 249)',
                  'border-top-left-radius': '6px',
                  'border-top-right-radius': '6px',
                  'border-bottom-left-radius': '6px',
                  'border-bottom-right-radius': '6px',
                },
                text: const {
                  'font-size': '12px',
                  'line-height': '16px',
                  'font-weight': '600',
                  'color': 'rgb(30, 41, 59)',
                },
                kids: ['Tag ${idx}_$c'],
              ),
          ],
        ),
      ],
    ),
  );

  // 3. Responsive CSS Grid + aspect-ratio tile.
  sections.add(
    _el(
      'section',
      id: 'p${idx}_grid',
      style: {
        'display': 'grid',
        'grid-template-columns': 'repeat(1, minmax(0, 1fr))',
        'column-gap': '${gap}px',
        'row-gap': '${gap}px',
      },
      ranges: [
        {
          'min': 0,
          'max': 479,
          'style': {'grid-template-columns': 'repeat(1, minmax(0, 1fr))'},
        },
        {
          'min': 480,
          'style': {'grid-template-columns': 'repeat($gridCols, minmax(0, 1fr))'},
        },
      ],
      kids: [
        _el(
          'div',
          id: 'p${idx}_ratio_box',
          style: {
            'display': 'flex',
            'flex-direction': 'column',
            'justify-content': 'space-between',
            'aspect-ratio': ratio,
            'padding-top': '10px',
            'padding-bottom': '10px',
            'padding-left': '10px',
            'padding-right': '10px',
            'background-color': accent,
            'border-top-left-radius': '10px',
            'border-top-right-radius': '10px',
            'border-bottom-left-radius': '10px',
            'border-bottom-right-radius': '10px',
          },
          kids: [
            _el(
              'span',
              id: 'p${idx}_ratio_lbl',
              text: const {
                'font-size': '12px',
                'line-height': '16px',
                'font-weight': '700',
                'color': 'rgb(255, 255, 255)',
              },
              kids: ['Ratio $ratio'],
            ),
            _el(
              'svg',
              id: 'p${idx}_ratio_svg',
              style: const {'display': 'block', 'width': '20px', 'height': '20px'},
              svg: _svgBadge('#ffffff'),
            ),
          ],
        ),
        for (var g = 0; g < gridCols; g++)
          _el(
            'div',
            id: 'p${idx}_gcell_$g',
            style: const {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '4px',
              'padding-top': '10px',
              'padding-bottom': '10px',
              'padding-left': '10px',
              'padding-right': '10px',
              'background-color': 'rgb(255, 255, 255)',
              'border-top-left-radius': '8px',
              'border-top-right-radius': '8px',
              'border-bottom-left-radius': '8px',
              'border-bottom-right-radius': '8px',
            },
            kids: [
              _el(
                'div',
                id: 'p${idx}_ghead_$g',
                text: const {
                  'font-size': '13px',
                  'line-height': '18px',
                  'font-weight': '700',
                  'color': 'rgb(15, 23, 42)',
                },
                kids: ['Metric ${g + 1}'],
              ),
              _el(
                'div',
                id: 'p${idx}_gval_$g',
                text: {'font-size': '16px', 'line-height': '22px', 'font-weight': '700', 'color': accent},
                kids: ['${12 + idx * 5 + g * 9}%'],
              ),
            ],
          ),
      ],
    ),
  );

  // 4. JSX-like repeated cards with component metadata + hover states.
  final repeatCount = 3 + rng.nextInt(2);
  sections.add(
    _el(
      'section',
      id: 'p${idx}_jsx_cards',
      style: {'display': 'flex', 'flex-direction': 'column', 'row-gap': '${gap}px'},
      kids: [
        for (var c = 0; c < repeatCount; c++)
          _el(
            'div',
            id: 'p${idx}_rcard_$c',
            component: {
              'name': 'FuzzSummaryCard',
              'props': {'title': 'Card $c', 'badge': 'P$idx-$c'},
            },
            style: {
              'display': 'flex',
              'flex-direction': 'row',
              'align-items': 'center',
              'justify-content': 'space-between',
              'column-gap': '8px',
              'padding-top': '10px',
              'padding-bottom': '10px',
              'padding-left': '12px',
              'padding-right': '12px',
              'background-color': c.isEven ? 'rgb(255, 255, 255)' : 'rgb(248, 250, 252)',
              'border-top-left-radius': '10px',
              'border-top-right-radius': '10px',
              'border-bottom-left-radius': '10px',
              'border-bottom-right-radius': '10px',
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
            },
            states: {
              'p${idx}_rcard_$c:hover': {
                'style': {'background-color': 'rgb(239, 246, 255)'},
              },
            },
            kids: [
              _el(
                'svg',
                id: 'p${idx}_rico_$c',
                style: const {'display': 'block', 'width': '18px', 'height': '18px', 'flex-shrink': '0'},
                svg: _svgBadge(accentHex),
              ),
              _el(
                'div',
                id: 'p${idx}_rtitle_$c',
                style: const {'display': 'block', 'min-width': '0px', 'flex-grow': '1', 'flex-shrink': '1'},
                text: const {
                  'font-size': '14px',
                  'line-height': '20px',
                  'font-weight': '600',
                  'color': 'rgb(15, 23, 42)',
                },
                kids: ['${_pick(rng, labels)} #$c'],
              ),
              _el(
                'span',
                id: 'p${idx}_rbadge_$c',
                style: const {
                  'display': 'inline-flex',
                  'flex-shrink': '0',
                  'padding-top': '2px',
                  'padding-bottom': '2px',
                  'padding-left': '8px',
                  'padding-right': '8px',
                  'background-color': 'rgb(224, 231, 255)',
                  'border-top-left-radius': '999px',
                  'border-top-right-radius': '999px',
                  'border-bottom-left-radius': '999px',
                  'border-bottom-right-radius': '999px',
                },
                text: const {
                  'font-size': '11px',
                  'line-height': '15px',
                  'font-weight': '700',
                  'color': 'rgb(30, 64, 175)',
                },
                kids: ['\$${29 + c * 20}'],
              ),
            ],
          ),
      ],
    ),
  );

  // 5. Interactive states: :checked checkbox + <details>/<summary> + <dialog>.
  final chkId = 'p${idx}_chk';
  final detId = 'p${idx}_det';
  final sumId = 'p${idx}_sum';
  final dlgId = 'p${idx}_dlg';
  final dlgOpenId = 'p${idx}_dlg_open';
  final dlgCloseId = 'p${idx}_dlg_close';
  openers['$detId:open'] = [sumId];
  closers['$detId:open'] = [sumId];
  openers['$dlgId:open'] = [dlgOpenId];
  closers['$dlgId:open'] = [dlgCloseId];

  sections.add(
    _el(
      'section',
      id: 'p${idx}_interactive',
      style: {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '8px',
        'padding-top': '10px',
        'padding-bottom': '10px',
        'padding-left': '12px',
        'padding-right': '12px',
        'background-color': 'rgb(255, 255, 255)',
        'border-top-left-radius': '10px',
        'border-top-right-radius': '10px',
        'border-bottom-left-radius': '10px',
        'border-bottom-right-radius': '10px',
      },
      kids: [
        _el(
          'label',
          id: 'p${idx}_chk_lbl',
          style: const {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center', 'column-gap': '8px'},
          kids: [
            _el(
              'input',
              id: chkId,
              attrs: const {'type': 'checkbox'},
              style: const {'display': 'inline-block', 'width': '16px', 'height': '16px', 'flex-shrink': '0'},
              states: {
                '$chkId:checked': {
                  'style': {'background-color': accent},
                },
              },
            ),
            _el(
              'span',
              id: 'p${idx}_chk_txt',
              style: const {'display': 'block', 'min-width': '0px', 'flex-grow': '1', 'flex-shrink': '1'},
              text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
              kids: ['Enable real-time notifications'],
            ),
          ],
        ),
        _el(
          'details',
          id: detId,
          style: const {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '6px',
            'padding-top': '8px',
            'padding-bottom': '8px',
            'padding-left': '10px',
            'padding-right': '10px',
            'background-color': 'rgb(248, 250, 252)',
            'border-top-left-radius': '8px',
            'border-top-right-radius': '8px',
            'border-bottom-left-radius': '8px',
            'border-bottom-right-radius': '8px',
          },
          states: {
            '$detId:open': {
              'attrs': {'open': ''},
            },
          },
          kids: [
            _el(
              'summary',
              id: sumId,
              style: const {'display': 'block', 'cursor': 'pointer'},
              text: const {
                'font-size': '13px',
                'line-height': '18px',
                'font-weight': '600',
                'color': 'rgb(15, 23, 42)',
              },
              kids: ['Details panel #$idx'],
            ),
            _el(
              'p',
              id: 'p${idx}_det_body',
              text: const {'font-size': '12px', 'line-height': '17px', 'color': 'rgb(71, 85, 105)'},
              kids: ['Expanded disclosure body content for fuzz page $idx.'],
            ),
          ],
        ),
        _el(
          'button',
          id: dlgOpenId,
          style: {
            'display': 'inline-flex',
            'align-self': 'flex-start',
            'padding-top': '6px',
            'padding-bottom': '6px',
            'padding-left': '12px',
            'padding-right': '12px',
            'background-color': accent,
            'border-top-left-radius': '8px',
            'border-top-right-radius': '8px',
            'border-bottom-left-radius': '8px',
            'border-bottom-right-radius': '8px',
          },
          text: const {'font-size': '13px', 'line-height': '18px', 'font-weight': '600', 'color': 'rgb(255, 255, 255)'},
          kids: ['Open Dialog'],
        ),
        _el(
          'dialog',
          id: dlgId,
          style: const {
            'display': 'none',
            'padding-top': '12px',
            'padding-bottom': '12px',
            'padding-left': '12px',
            'padding-right': '12px',
            'background-color': 'rgb(255, 255, 255)',
            'border-top-left-radius': '10px',
            'border-top-right-radius': '10px',
            'border-bottom-left-radius': '10px',
            'border-bottom-right-radius': '10px',
          },
          states: {
            '$dlgId:open': {
              'attrs': {'open': ''},
              'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
            },
          },
          kids: [
            _el(
              'p',
              id: 'p${idx}_dlg_txt',
              text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
              kids: ['Dialog details for page $idx'],
            ),
            _el(
              'button',
              id: dlgCloseId,
              style: const {
                'display': 'inline-flex',
                'padding-top': '4px',
                'padding-bottom': '4px',
                'padding-left': '10px',
                'padding-right': '10px',
                'background-color': 'rgb(226, 232, 240)',
                'border-top-left-radius': '6px',
                'border-top-right-radius': '6px',
                'border-bottom-left-radius': '6px',
                'border-bottom-right-radius': '6px',
              },
              text: const {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(15, 23, 42)'},
              kids: ['Close'],
            ),
          ],
        ),
      ],
    ),
  );

  // 6. Table (fixed or auto layout) with responsive hidden column.
  sections.add(
    _el(
      'section',
      id: 'p${idx}_tbl_wrap',
      style: const {
        'display': 'block',
        'width': '100%',
        'overflow-x': 'auto',
        'padding-top': '8px',
        'padding-bottom': '8px',
        'padding-left': '8px',
        'padding-right': '8px',
        'background-color': 'rgb(255, 255, 255)',
        'border-top-left-radius': '8px',
        'border-top-right-radius': '8px',
        'border-bottom-left-radius': '8px',
        'border-bottom-right-radius': '8px',
      },
      kids: [
        _el(
          'table',
          id: 'p${idx}_tbl',
          style: {
            'display': 'table',
            'width': '100%',
            'table-layout': fixedTable ? 'fixed' : 'auto',
            'border-collapse': 'collapse',
          },
          kids: [
            _el(
              'thead',
              id: 'p${idx}_thead',
              style: const {'display': 'table-header-group'},
              kids: [
                _el(
                  'tr',
                  id: 'p${idx}_thr',
                  style: const {'display': 'table-row'},
                  kids: [
                    for (final (c, colName) in const ['Item', 'Region', 'Status'].indexed)
                      _el(
                        'th',
                        id: 'p${idx}_th_$c',
                        style: const {
                          'display': 'table-cell',
                          'padding-top': '6px',
                          'padding-bottom': '6px',
                          'padding-left': '6px',
                          'padding-right': '6px',
                        },
                        ranges: c == 1
                            ? const [
                                {
                                  'min': 0,
                                  'max': 479,
                                  'style': {'display': 'none'},
                                },
                                {
                                  'min': 480,
                                  'style': {'display': 'table-cell'},
                                },
                              ]
                            : null,
                        text: const {
                          'font-size': '12px',
                          'line-height': '16px',
                          'font-weight': '700',
                          'color': 'rgb(15, 23, 42)',
                        },
                        kids: [colName],
                      ),
                  ],
                ),
              ],
            ),
            _el(
              'tbody',
              id: 'p${idx}_tbody',
              style: const {'display': 'table-row-group'},
              kids: [
                for (var r = 0; r < 2; r++)
                  _el(
                    'tr',
                    id: 'p${idx}_tr_$r',
                    style: const {'display': 'table-row'},
                    kids: [
                      _el(
                        'td',
                        id: 'p${idx}_td0_$r',
                        style: const {
                          'display': 'table-cell',
                          'padding-top': '6px',
                          'padding-bottom': '6px',
                          'padding-left': '6px',
                          'padding-right': '6px',
                        },
                        text: const {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(15, 23, 42)'},
                        kids: ['Row $r'],
                      ),
                      _el(
                        'td',
                        id: 'p${idx}_td1_$r',
                        style: const {
                          'display': 'table-cell',
                          'padding-top': '6px',
                          'padding-bottom': '6px',
                          'padding-left': '6px',
                          'padding-right': '6px',
                        },
                        ranges: const [
                          {
                            'min': 0,
                            'max': 479,
                            'style': {'display': 'none'},
                          },
                          {
                            'min': 480,
                            'style': {'display': 'table-cell'},
                          },
                        ],
                        text: const {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(71, 85, 105)'},
                        kids: ['APAC'],
                      ),
                      _el(
                        'td',
                        id: 'p${idx}_td2_$r',
                        style: const {
                          'display': 'table-cell',
                          'padding-top': '6px',
                          'padding-bottom': '6px',
                          'padding-left': '6px',
                          'padding-right': '6px',
                        },
                        text: const {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(15, 118, 110)'},
                        kids: ['OK'],
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ],
    ),
  );

  // 7. Fixed-height card with scrollable inner body + horizontal scroll strip.
  sections.add(
    _el(
      'section',
      id: 'p${idx}_fixed_scroll',
      style: {
        'display': 'flex',
        'flex-direction': 'column',
        'height': '${cardH}px',
        'row-gap': '6px',
        'padding-top': '10px',
        'padding-bottom': '10px',
        'padding-left': '10px',
        'padding-right': '10px',
        'background-color': 'rgb(255, 255, 255)',
        'border-top-left-radius': '10px',
        'border-top-right-radius': '10px',
        'border-bottom-left-radius': '10px',
        'border-bottom-right-radius': '10px',
      },
      kids: [
        _el(
          'div',
          id: 'p${idx}_fs_hdr',
          text: const {'font-size': '13px', 'line-height': '18px', 'font-weight': '700', 'color': 'rgb(15, 23, 42)'},
          kids: ['ACTIVITY STREAM #$idx'],
        ),
        _el(
          'div',
          id: 'p${idx}_fs_body',
          style: const {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '4px',
            'overflow-y': 'auto',
            'min-height': '0px',
            'flex-grow': '1',
            'flex-shrink': '1',
          },
          kids: [
            for (var line = 0; line < 4; line++)
              _el(
                'p',
                id: 'p${idx}_fs_l$line',
                text: const {'font-size': '12px', 'line-height': '17px', 'color': 'rgb(71, 85, 105)'},
                kids: ['Event entry #$line for workspace $idx'],
              ),
          ],
        ),
      ],
    ),
  );

  // 8. Horizontal overflow-x: auto strip.
  sections.add(
    _el(
      'section',
      id: 'p${idx}_hscroll',
      style: const {'display': 'block', 'width': '100%', 'overflow-x': 'auto', 'overflow-y': 'visible'},
      kids: [
        _el(
          'div',
          id: 'p${idx}_hstrip',
          style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
          kids: [
            for (var k = 0; k < 4; k++)
              _el(
                'div',
                id: 'p${idx}_htile_$k',
                style: const {
                  'display': 'flex',
                  'align-items': 'center',
                  'justify-content': 'center',
                  'width': '130px',
                  'height': '44px',
                  'flex-shrink': '0',
                  'background-color': 'rgb(226, 232, 240)',
                  'border-top-left-radius': '8px',
                  'border-top-right-radius': '8px',
                  'border-bottom-left-radius': '8px',
                  'border-bottom-right-radius': '8px',
                },
                text: const {
                  'font-size': '12px',
                  'line-height': '16px',
                  'font-weight': '600',
                  'color': 'rgb(15, 23, 42)',
                },
                kids: ['Tile ${idx}_$k'],
              ),
          ],
        ),
      ],
    ),
  );

  // Shuffle interior sections (keeping sticky header first) for broader structural search.
  final bodySections = sections.sublist(1)..shuffle(rng);
  final ordered = [sections.first, ...bodySections];

  final root = _el(
    'body',
    id: 'p${idx}_body',
    style: {
      'display': 'flex',
      'flex-direction': 'column',
      'row-gap': '${gap}px',
      'padding-top': '10px',
      'padding-bottom': '10px',
      'padding-left': '10px',
      'padding-right': '10px',
      'background-color': surface,
    },
    kids: ordered,
  );

  return _buildIrPageJson(
    root,
    tokens: {'--accent': accent, '--surface': surface},
    darkTokens: const {'--accent': 'rgb(96, 165, 250)', '--surface': 'rgb(15, 23, 42)'},
    openers: openers,
    closers: closers,
  );
}

// ---------------------------------------------------------------------------
// Multi-Feature Randomized HTML Page Generator (`--mode html`)
// ---------------------------------------------------------------------------

String generateFuzzHtmlPage(int idx, Random rng) {
  const accents = ['#2563eb', '#0f766e', '#7c3aed', '#b45309', '#be123c'];
  final accent = _pick(rng, accents);
  final gap = _pick(rng, const [6, 8, 12]);
  final fs = _pick(rng, const [13, 14, 16]);
  final gridCols = _pick(rng, const [2, 3]);
  final ratio = _pick(rng, const ['16 / 9', '4 / 3', '3 / 2']);
  final rowH = _pick(rng, const [44, 48, 56]);
  final cardH = _pick(rng, const [120, 140]);

  final sections = <String>[
    '''
  <section class="card resp-row">
    <div style="min-width:0;flex:1 1 auto">
      <h2 style="margin:0;font-size:${fs + 2}px;line-height:${((fs + 2) * 1.35).round()}px;text-transform:uppercase">Fuzz Overview #$idx</h2>
      <p style="margin:4px 0 0;color:#475569">Responsive typography &amp; multi-scale wrapping test.</p>
    </div>
    <span class="badge">LIVE #$idx</span>
  </section>''',
    '''
  <section class="grid-box">
    <div class="ratio-tile">Ratio $ratio</div>
    <div class="card"><strong>Metric A</strong><div>${10 + idx * 3}%</div></div>
    <div class="card"><strong>Metric B</strong><div>${40 + idx * 5}%</div></div>
  </section>''',
    '''
  <section class="card" style="overflow-x:auto">
    <table style="width:100%;border-collapse:collapse;table-layout:${idx.isEven ? 'fixed' : 'auto'}">
      <thead><tr><th>Item</th><th class="hide-sm">Region</th><th>Status</th></tr></thead>
      <tbody>
        <tr><td>Row 1</td><td class="hide-sm">APAC</td><td>OK</td></tr>
        <tr><td>Row 2</td><td class="hide-sm">EMEA</td><td>OK</td></tr>
      </tbody>
    </table>
  </section>''',
    '''
  <section class="card" style="display:flex;flex-direction:column;gap:8px">
    <label style="display:flex;align-items:center;gap:8px">
      <input type="checkbox" class="chk">
      <span>Toggle interactive option #$idx</span>
    </label>
    <details class="disc">
      <summary>Details disclosure #$idx</summary>
      <p style="margin:6px 0 0;color:#475569">Disclosure content body.</p>
    </details>
  </section>''',
    '''
  <section class="card scroll-card">
    <strong>Activity Stream #$idx</strong>
    <div class="scroll-body">
      <p style="margin:0">Line 1</p>
      <p style="margin:0">Line 2</p>
      <p style="margin:0">Line 3</p>
      <p style="margin:0">Line 4</p>
    </div>
  </section>''',
    '''
  <section style="overflow-x:auto;width:100%">
    <div style="display:flex;gap:8px">
      <div class="htile">Strip 1</div>
      <div class="htile">Strip 2</div>
      <div class="htile">Strip 3</div>
      <div class="htile">Strip 4</div>
    </div>
  </section>''',
  ]..shuffle(rng);

  return '''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<style>
* { box-sizing: border-box; }
body { margin: 0; font-family: sans-serif; font-size: ${fs}px; line-height: ${(fs * 1.4).round()}px; color: #0f172a; background: #f8fafc; }
.shell { display: flex; flex-direction: column; gap: ${gap}px; padding: 10px; width: 100%; }
.hdr { position: sticky; top: 0; display: flex; align-items: center; justify-content: space-between; gap: 8px; height: ${rowH}px; padding: 0 12px; background: #fff; border-bottom: 1px solid #e2e8f0; }
.card { background: #fff; border: 1px solid #e2e8f0; border-radius: 10px; padding: 10px; }
.resp-row { display: flex; flex-direction: column; gap: 8px; }
.badge { flex-shrink: 0; white-space: nowrap; padding: 4px 10px; border-radius: 999px; background: $accent; color: #fff; font-weight: 700; font-size: 12px; }
.badge:hover { background: #0f172a; }
.grid-box { display: grid; grid-template-columns: 1fr; gap: ${gap}px; }
.ratio-tile { aspect-ratio: $ratio; background: $accent; color: #fff; border-radius: 10px; padding: 10px; font-weight: 700; }
.scroll-card { display: flex; flex-direction: column; height: ${cardH}px; gap: 6px; }
.scroll-body { overflow-y: auto; min-height: 0; flex: 1 1 auto; }
.htile { width: 130px; height: 44px; flex-shrink: 0; display: flex; align-items: center; justify-content: center; background: #e2e8f0; border-radius: 8px; font-weight: 600; }
.hide-sm { display: none; }
td, th { border: 1px solid #cbd5e1; padding: 6px; text-align: left; }
@media (min-width: 640px) {
  .resp-row { flex-direction: row; align-items: center; justify-content: space-between; }
  .grid-box { grid-template-columns: repeat($gridCols, minmax(0, 1fr)); }
  .hide-sm { display: table-cell; }
}
</style>
</head>
<body>
<header class="hdr">
  <span style="min-width:0;flex:1 1 auto;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:700">Fuzz HTML #$idx</span>
  <span class="badge">SEARCH</span>
</header>
<main class="shell">
${sections.join('\n')}
</main>
</body>
</html>
''';
}

// ---------------------------------------------------------------------------
// Subprocess Helpers (Reader, Pub, Analyze, Live Flutter Test)
// ---------------------------------------------------------------------------

String _repoRootFromScript() {
  final scriptFile = File(Platform.script.toFilePath()).absolute;
  // emitter/tool/fuzz_search.dart -> repo root is 3 parents up.
  return scriptFile.parent.parent.parent.path;
}

Future<Map<String, ({Page page, Map<String, dynamic> json})>> _readHtmlBatch(
  List<({String id, String filePath})> jobs, {
  required String tempRoot,
  required List<double> widths,
}) async {
  final listFile = File('$tempRoot/pages.tsv')
    ..writeAsStringSync([for (final j in jobs) '${j.id}\t${j.filePath}'].join('\n'));
  final irDir = Directory('$tempRoot/ir')..createSync(recursive: true);
  final intWidths = {for (final w in widths) w.round()}.toList()..sort();
  final res = await Process.run('bun', [
    'src/cli.ts',
    '--pages',
    listFile.path,
    '-o',
    irDir.path,
    '--viewport',
    '390x844',
    if (intWidths.isNotEmpty) ...['--widths', intWidths.join(',')],
  ], workingDirectory: '${_repoRootFromScript()}/reader');
  if (res.exitCode != 0) {
    throw StateError('bun reader failed (${res.exitCode}):\n${res.stdout}\n${res.stderr}');
  }
  final out = <String, ({Page page, Map<String, dynamic> json})>{};
  for (final j in jobs) {
    final pageFile = File('${irDir.path}/${j.id}/page.json');
    final parsed = jsonDecode(pageFile.readAsStringSync()) as Map<String, dynamic>;
    out[j.id] = (page: Page.fromJson(parsed, id: j.id), json: parsed);
  }
  return out;
}

Future<void> _pubGet(String pkgDir) async {
  var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir);
  if (pub.exitCode != 0) {
    pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: pkgDir);
  }
  if (pub.exitCode != 0) {
    throw StateError('flutter pub get failed:\n${pub.stdout}\n${pub.stderr}');
  }
}

Future<ProcessResult> _dartAnalyze(String pkgDir) =>
    Process.run(_dart, ['analyze', '--fatal-infos', '--fatal-warnings'], workingDirectory: pkgDir);

Future<ProcessResult> _flutterTest(String pkgDir, String testPath) =>
    Process.run(_flutter, ['test', '--no-pub', testPath], workingDirectory: pkgDir);

// ---------------------------------------------------------------------------
// Main Runner
// ---------------------------------------------------------------------------

Future<void> main(List<String> args) async {
  final _CliConfig? cfg;
  try {
    cfg = _parseArgs(args);
  } on FormatException catch (e) {
    stderr.writeln('Error: ${e.message}');
    _printUsage();
    exitCode = 64;
    return;
  }
  if (cfg == null) return;

  final watch = Stopwatch()..start();
  final fuzzOptions = _optionsFor(cfg);
  stdout.writeln(
    '[fuzz_search] seed=${cfg.seed} mode=${cfg.mode} policy=${(cfg.layoutPolicy ?? LayoutPolicyConfig.policy).name} '
    'pages=${cfg.pages} widths=${cfg.widths.map((w) => w.toInt()).join(",")} '
    'scales=${cfg.scales.join(",")} live=${cfg.live} shrink=${cfg.shrink}',
  );

  final tmp = Directory.systemTemp.createTempSync('h2f_fuzz_search_');
  try {
    final rng = Random(cfg.seed);
    final pageIds = <String>[];
    final pages = <Page>[];
    final irJsonById = <String, Map<String, dynamic>>{};
    final htmlById = <String, String>{};

    if (cfg.mode == 'ir') {
      for (var i = 0; i < cfg.pages; i++) {
        final id = 'fuzz_ir_$i';
        final json = generateFuzzIrPage(i, rng);
        pageIds.add(id);
        irJsonById[id] = json;
        pages.add(
          Page.fromJson(
            json,
            id: id,
            resources: const PageResources(fonts: []),
          ),
        );
      }
    } else {
      final htmlDir = Directory('${tmp.path}/html')..createSync(recursive: true);
      final jobs = <({String id, String filePath})>[];
      for (var i = 0; i < cfg.pages; i++) {
        final id = 'fuzz_html_$i';
        final html = generateFuzzHtmlPage(i, rng);
        final file = File('${htmlDir.path}/$id.html')..writeAsStringSync(html);
        pageIds.add(id);
        htmlById[id] = html;
        jobs.add((id: id, filePath: file.path));
      }
      final read = await _readHtmlBatch(jobs, tempRoot: tmp.path, widths: cfg.widths);
      for (final id in pageIds) {
        pages.add(read[id]!.page);
        irJsonById[id] = read[id]!.json;
      }
    }

    // 1. Single-page Emitter(..., verifyIr: true) check + auto-shrink on failure.
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      try {
        Emitter(page, Tokens(), options: fuzzOptions)
          ..lower()
          ..render();
      } on Object catch (err, st) {
        final sig = EmitFailureSignature.capture(err, st);
        stderr.writeln('[fuzz_search] EMIT/VERIFY FAILED on ${page.id} (seed=${cfg.seed}, sig=$sig): $err');
        if (cfg.shrink) {
          await _shrinkEmitFailure(
            cfg: cfg,
            id: page.id,
            irJson: irJsonById[page.id]!,
            html: htmlById[page.id],
            signature: sig,
            tmp: tmp,
          );
        }
        exitCode = 1;
        return;
      }
    }

    // 2. Multi-page writePackage(..., verifyIr: true).
    final pkgDir = Directory('${tmp.path}/fuzz_pkg')..createSync(recursive: true);
    final Converted converted;
    try {
      converted = writePackage(pages, pkgDir.path, name: 'fuzz_search_pkg', options: fuzzOptions);
    } on Object catch (err, st) {
      final sig = EmitFailureSignature.capture(err, st);
      stderr.writeln('[fuzz_search] writePackage FAILED (seed=${cfg.seed}, sig=$sig): $err');
      if (cfg.shrink) {
        for (final id in pageIds) {
          bool failsOne(Map<String, dynamic> cand) {
            final probeDir = Directory('${tmp.path}/shrink_wp')..createSync(recursive: true);
            try {
              final p = Page.fromJson(
                cand,
                id: id,
                resources: const PageResources(fonts: []),
              );
              writePackage([p], probeDir.path, name: 'fuzz_shrink_pkg', options: fuzzOptions);
              return false;
            } on Object catch (candErr, candSt) {
              return sig.matches(candErr, candSt);
            } finally {
              if (probeDir.existsSync()) probeDir.deleteSync(recursive: true);
            }
          }

          if (failsOne(irJsonById[id]!)) {
            final shrunk = shrinkPageJson(irJsonById[id]!, failsOne, maxSteps: 100);
            _printIrShrink(id, cfg.seed, shrunk);
            break;
          }
        }
      }
      exitCode = 1;
      return;
    }

    // 3. `flutter pub get` + optional live test generation + `dart analyze --fatal-infos --fatal-warnings`.
    await _pubGet(pkgDir.path);
    var controlCount = 0;
    File? liveTestFile;
    if (cfg.live) {
      final viewports = <(double, double)>[for (final w in cfg.widths) (w, w <= 360 ? 568.0 : 844.0)];
      final configs = buildViewportScaleMatrix(viewports: viewports, scales: cfg.scales);
      controlCount = 2 * configs.length;
      final testSource = generateLiveOverflowTestSource(
        harnessName: 'fuzz_search',
        packageName: 'fuzz_search_pkg',
        screenClassesById: {for (final em in converted.emitted.emitters) em.page.id: em.screenClass},
        configs: configs,
        seedLabel: 'seed=${cfg.seed}',
      );
      liveTestFile = File('${pkgDir.path}/test/fuzz_search_live_test.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(testSource);
    }

    final analyzeRes = await _dartAnalyze(pkgDir.path);
    if (analyzeRes.exitCode != 0) {
      final analyzeOut = '${analyzeRes.stdout}\n${analyzeRes.stderr}';
      final analyzeSig = AnalyzeFailureSignature.parse(analyzeOut);
      stderr.writeln(
        '[fuzz_search] dart analyze FAILED (seed=${cfg.seed}, sig=$analyzeSig):\n$analyzeOut',
      );
      if (cfg.shrink) {
        if (liveTestFile != null && liveTestFile.existsSync()) {
          liveTestFile.deleteSync();
        }
        await _shrinkAnalyzeFailure(
          cfg: cfg,
          pageIds: pageIds,
          irJsonById: irJsonById,
          htmlById: htmlById,
          signature: analyzeSig,
          basePkgDir: pkgDir.path,
          tmp: tmp,
        );
      }
      exitCode = 1;
      return;
    }

    // 4. Optional live `flutter test` across widths x 3 text scales with broken controls.
    if (liveTestFile != null) {
      final run = await _flutterTest(pkgDir.path, liveTestFile.path);
      if (run.exitCode != 0) {
        final combined = '${run.stdout}\n${run.stderr}';
        stderr.writeln('[fuzz_search] LIVE FLUTTER TEST FAILED (seed=${cfg.seed}):\n$combined');
        if (cfg.shrink) {
          final parsedFailures = parseLiveOverflowFailures(combined);
          if (parsedFailures.isNotEmpty) {
            final first = parsedFailures.first;
            final failingId = first.screenId;
            if (irJsonById.containsKey(failingId)) {
              await _shrinkLiveFailure(
                cfg: cfg,
                failure: first,
                irJson: irJsonById[failingId]!,
                html: htmlById[failingId],
                pkgDir: pkgDir.path,
                tmp: tmp,
              );
            }
          }
        }
        exitCode = 1;
        return;
      }
    }

    stdout.writeln(
      '[fuzz_search] PASS: seed=${cfg.seed} mode=${cfg.mode} pages=${cfg.pages} '
      'verifyIr=ok analyze=ok live=${cfg.live ? "ok (controls=$controlCount)" : "skipped"} '
      'elapsed=${watch.elapsedMilliseconds}ms',
    );
  } finally {
    if (cfg.keepTemp) {
      stdout.writeln('[fuzz_search] Kept temp workspace: ${tmp.path}');
    } else if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  }
}

void _printIrShrink(String id, int seed, ShrinkResult<Map<String, dynamic>> shrunk) {
  stderr.writeln(
    '[fuzz_search] Minimal IR repro for "$id" (seed=$seed; '
    '${shrunk.originalSize} -> ${shrunk.shrunkSize} nodes in ${shrunk.steps} steps):\n'
    '${const JsonEncoder.withIndent('  ').convert(shrunk.minimalValue)}',
  );
}

void _printHtmlShrink(String id, int seed, ShrinkResult<String> shrunk) {
  stderr.writeln(
    '[fuzz_search] Minimal HTML repro for "$id" (seed=$seed; '
    '${shrunk.originalSize} -> ${shrunk.shrunkSize} elements in ${shrunk.steps} steps):\n'
    '${shrunk.minimalValue}',
  );
}

Future<void> _shrinkEmitFailure({
  required _CliConfig cfg,
  required String id,
  required Map<String, dynamic> irJson,
  required String? html,
  required EmitFailureSignature signature,
  required Directory tmp,
}) async {
  if (cfg.mode == 'html' && html != null) {
    var step = 0;
    final shrunk = await shrinkHtmlSectionsAsync(html, (candHtml) async {
      final probeDir = Directory('${tmp.path}/shrink_emit_${step++}')..createSync(recursive: true);
      final f = File('${probeDir.path}/$id.html')..writeAsStringSync(candHtml);
      try {
        final read = await _readHtmlBatch([(id: id, filePath: f.path)], tempRoot: probeDir.path, widths: cfg.widths);
        Emitter(read[id]!.page, Tokens(), options: _optionsFor(cfg))
          ..lower()
          ..render();
        return false;
      } on Object catch (err, st) {
        return signature.matches(err, st);
      } finally {
        if (probeDir.existsSync()) probeDir.deleteSync(recursive: true);
      }
    }, maxSteps: 40);
    _printHtmlShrink(id, cfg.seed, shrunk);
    return;
  }

  final shrunk = shrinkPageJson(irJson, (candJson) {
    try {
      final p = Page.fromJson(
        candJson,
        id: id,
        resources: const PageResources(fonts: []),
      );
      Emitter(p, Tokens(), options: _optionsFor(cfg))
        ..lower()
        ..render();
      return false;
    } on Object catch (err, st) {
      return signature.matches(err, st);
    }
  }, maxSteps: 120);
  _printIrShrink(id, cfg.seed, shrunk);
}

Future<void> _shrinkAnalyzeFailure({
  required _CliConfig cfg,
  required List<String> pageIds,
  required Map<String, Map<String, dynamic>> irJsonById,
  required Map<String, String> htmlById,
  required AnalyzeFailureSignature signature,
  required String basePkgDir,
  required Directory tmp,
}) async {
  Future<bool> failsAnalyzeIr(String id, Map<String, dynamic> candJson) async {
    try {
      final libDir = Directory('$basePkgDir/lib');
      if (libDir.existsSync()) libDir.deleteSync(recursive: true);
      final p = Page.fromJson(
        candJson,
        id: id,
        resources: const PageResources(fonts: []),
      );
      writePackage([p], basePkgDir, name: 'fuzz_search_pkg', options: _optionsFor(cfg));
      final res = await _dartAnalyze(basePkgDir);
      if (res.exitCode == 0) return false;
      return signature.matches('${res.stdout}\n${res.stderr}');
    } on Object {
      // Do not mistake an emit/parse crash for the original analyzer diagnostic.
      return false;
    }
  }

  for (final id in pageIds) {
    if (await failsAnalyzeIr(id, irJsonById[id]!)) {
      final shrunk = await shrinkPageJsonAsync(irJsonById[id]!, (cand) => failsAnalyzeIr(id, cand), maxSteps: 40);
      _printIrShrink(id, cfg.seed, shrunk);
      return;
    }
  }
}

Future<void> _shrinkLiveFailure({
  required _CliConfig cfg,
  required LiveOverflowFailure failure,
  required Map<String, dynamic> irJson,
  required String? html,
  required String pkgDir,
  required Directory tmp,
}) async {
  final id = failure.screenId;
  final singleConfig = <(double, double, double)>[(failure.width, failure.height, failure.scale)];
  final signature = LiveFailureSignature.fromFailure(failure);

  Future<bool> failsLivePage(Page page) async {
    try {
      final libDir = Directory('$pkgDir/lib');
      if (libDir.existsSync()) libDir.deleteSync(recursive: true);
      final converted = writePackage([page], pkgDir, name: 'fuzz_search_pkg', options: _optionsFor(cfg));
      final testFile = File('$pkgDir/test/fuzz_search_live_test.dart')
        ..writeAsStringSync(
          generateLiveOverflowTestSource(
            harnessName: 'fuzz_shrink',
            packageName: 'fuzz_search_pkg',
            screenClassesById: {for (final em in converted.emitted.emitters) em.page.id: em.screenClass},
            configs: singleConfig,
            seedLabel: 'seed=${cfg.seed}',
          ),
        );
      final run = await _flutterTest(pkgDir, testFile.path);
      if (run.exitCode == 0) return false;
      return signature.matchesOutput('${run.stdout}\n${run.stderr}');
    } on Object {
      // Do not mistake an emit/parse crash for the original live test failure.
      return false;
    }
  }

  if (cfg.mode == 'html' && html != null) {
    var step = 0;
    final shrunk = await shrinkHtmlSectionsAsync(html, (candHtml) async {
      final probeDir = Directory('${tmp.path}/shrink_live_${step++}')..createSync(recursive: true);
      final f = File('${probeDir.path}/$id.html')..writeAsStringSync(candHtml);
      try {
        final read = await _readHtmlBatch([(id: id, filePath: f.path)], tempRoot: probeDir.path, widths: cfg.widths);
        return await failsLivePage(read[id]!.page);
      } on Object {
        return false;
      } finally {
        if (probeDir.existsSync()) probeDir.deleteSync(recursive: true);
      }
    }, maxSteps: 25);
    _printHtmlShrink(id, cfg.seed, shrunk);
    return;
  }

  final shrunk = await shrinkPageJsonAsync(irJson, (candJson) async {
    try {
      final p = Page.fromJson(
        candJson,
        id: id,
        resources: const PageResources(fonts: []),
      );
      return await failsLivePage(p);
    } on Object {
      return false;
    }
  }, maxSteps: 25);
  _printIrShrink(id, cfg.seed, shrunk);
}
