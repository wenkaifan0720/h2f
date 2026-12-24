/// Wave 17-Hotfix regression tests for the 2 Phase 2 DEV regressions:
///
/// 1. DEV 39 (`pure_states.dart` + `variants/merge.dart`):
///    - `ListenableBuilder` (and any `builder:` / `Fn`-bearing widget or widget
///      slot) must NOT walk past nested wrap-safe widgets with
///      `stopAtWrapSafe: false` when searching for `context.keyframes`, which
///      previously caused root `ListenableBuilder`s to swallow descendant
///      animations, nest the entire page inside an `*Anim` class, leave outer
///      `_trackN` fields unused, and cross-bind `_track2` across animations.
///    - `_isWrapSafeWidget` must treat value classes (`InnerShadow`,
///      `OuterShadow`, `LayeredDecoration`, `LinearGradient`, etc.) as
///      non-widgets so `stopAtWrapSafe: true` never stops on a decoration or
///      gradient.
///    - An outer `_AnimWidgetDef` whose `builderBody` still contains another
///      element's keyframes must force `useBuilder: true` on any inner anim
///      enclosing outer `_trackN`/`child!` refs so tracks are never orphaned or
///      shadowed.
///    - Childless `DecoratedBox(decoration: InnerShadow(...))` (e.g., an empty
///      animated/hovered `<span>` gaining an inset shadow) must align with `null`
///      in `_neutralWrap` so it lowers to a typed `DecorationTween` instead of
///      `ConstantTween<dynamic>(const DecoratedBox(...))`.
///
/// 2. DEV 44 (`shape/extract.dart`):
///    - `_finishWidgets` must defer `_retainUsedWidgets()` until AFTER the
///      post-extraction rollback + `condHistory` fixpoint loop completes, and
///      clear any dangling `Ref.call`s on both rollback and pruning, so rolling
///      back an outer `_Def` (or restoring `condHistory`) can never expose a
///      shadowed `Ref.call` pointing to an already-deleted inner `_Def`.
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  String? name,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, dynamic>? states,
  Map<String, dynamic>? component,
  List<dynamic>? kids,
  List<Map<String, dynamic>>? ranges,
  String? svg,
}) => {
  'id': id,
  'tag': tag,
  if (name != null) 'name': name,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (states != null) 'states': states,
  if (component != null) 'component': component,
  if (ranges != null) 'ranges': ranges,
  if (svg != null) 'svg': svg,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

({String screen, String styles, List<IrViolation> violations}) _emitOne(
  Map<String, dynamic> root, {
  String id = 'wave17_demo',
  int width = 1200,
  int height = 800,
  Map<String, List<String>>? stateIndex,
  Map<String, dynamic>? keyframes,
  List<Map<String, dynamic>>? widths,
  Options options = const Options(
    plain: true,
    states: true,
    foldRepeats: true,
    splitStyles: true,
    useCssBoxRuntime: true,
  ),
}) {
  final page = Page.fromJson({
    'viewport': {'width': width, 'height': height},
    'width': width,
    'height': height,
    'fonts': const [],
    if (stateIndex != null) 'stateIndex': stateIndex,
    if (keyframes != null) 'keyframes': keyframes,
    if (widths != null) 'widths': widths,
    'root': root,
  }, id: id);
  final dir = Directory.systemTemp.createTempSync('h2f_w17_');
  try {
    final out = emitPages([page], dir.path, options);
    final violations = verifyEmitterInvariants(out);
    return (
      screen: out.sources['$id.dart'] ?? '',
      styles: out.sources['${id}_styles.dart'] ?? '',
      violations: violations,
    );
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// Asserts that every private widget class instantiated in [screen] has a
/// corresponding `class _Name` declaration in [screen] (catching dangling
/// `_Def` calls left behind by extraction rollback or pruning).
void _expectNoUndefinedPrivateClasses(String screen) {
  final declared = {
    for (final m in RegExp(r'\bclass\s+(_[A-Z][A-Za-z0-9_]*)\b').allMatches(screen)) m[1]!,
  };
  final called = {
    for (final m in RegExp(r'(?:const\s+|new\s+|(?<![.\w]))(_[A-Z][A-Za-z0-9_]*)\s*\(').allMatches(screen)) m[1]!,
  };
  // Ignore runtime/helper names that are not screen-local class declarations.
  called.removeAll(declared);
  expect(called, isEmpty, reason: 'Dangling references to undeclared private widget classes: $called');
}

/// Asserts that every `static final _trackN` field declared inside any `*Anim`
/// class is actually referenced inside that class's `build` method.
void _expectAllAnimTracksUsed(String screen) {
  final classRx = RegExp(r'class\s+(_[A-Za-z0-9_]*Anim)\s+extends\s+StatelessWidget\s*\{');
  for (final m in classRx.allMatches(screen)) {
    final cls = m[1]!;
    final start = m.start;
    var depth = 0;
    var end = screen.length;
    for (var i = m.end - 1; i < screen.length; i++) {
      final ch = screen[i];
      if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) {
          end = i + 1;
          break;
        }
      }
    }
    final body = screen.substring(start, end);
    final buildIdx = body.indexOf('Widget build(');
    expect(buildIdx, isNonNegative, reason: '$cls should define build()');
    final header = body.substring(0, buildIdx);
    final buildMethod = body.substring(buildIdx);
    for (final tm in RegExp(r'static\s+final\s+(_track\d+)\s*=').allMatches(header)) {
      final track = tm[1]!;
      expect(
        RegExp('\\b${RegExp.escape(track)}\\b').hasMatch(buildMethod),
        isTrue,
        reason: '$cls declares $track but never references it in build():\n$body',
      );
    }
  }
}

void main() {
  group('Wave 17-Hotfix Regression 1: Keyframes inside ListenableBuilder & childless InnerShadow', () {
    const sparkSvg =
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="20" height="20">'
        '<path d="M12 2L14 10L22 12L14 14L12 22L10 14L2 12L10 10Z" fill="#6EA8FE"/></svg>';

    test('root ListenableBuilder does not swallow descendant keyframes and childless InnerShadow uses DecorationTween', () {
      // Mirrors DEV 39: root modal checkbox creates a top-level ListenableBuilder
      // wrapping a Stack containing both a spinning spark SVG and an empty pulsing
      // live-orb <span> whose keyframes animate transform: scale + inset box-shadow.
      final root = _el(
        'body',
        id: 'body',
        style: const {
          'display': 'block',
          'background-color': 'rgb(250, 246, 239)',
          'width': '1200px',
          'min-height': '800px',
        },
        kids: [
          _el(
            'input',
            id: 'modal_toggle',
            attrs: const {'type': 'checkbox', 'id': 'modal_toggle'},
            style: const {'display': 'none'},
            states: const {
              'modal_toggle:checked': {
                'style': {'display': 'none'},
              },
            },
          ),
          _el(
            'div',
            id: 'page_wrap',
            style: const {'display': 'block', 'position': 'relative', 'padding': '20px'},
            kids: [
              _el(
                'label',
                id: 'open_btn',
                attrs: const {'for': 'modal_toggle'},
                style: const {'display': 'inline-block', 'padding': '8px 12px', 'background-color': 'rgb(30, 41, 59)', 'color': 'rgb(255, 255, 255)'},
                kids: const ['Open Modal'],
              ),
              _el(
                'div',
                id: 'tutor_card',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'align-items': 'center',
                  'gap': '12px',
                  'padding': '16px',
                  'background-color': 'rgb(22, 30, 46)',
                },
                kids: [
                  _el(
                    'svg',
                    id: 'spark_icon',
                    name: 'GeminiSparkIcon',
                    attrs: const {'class': 'spark-spin', 'aria-hidden': 'true'},
                    svg: sparkSvg,
                    style: const {
                      'display': 'block',
                      'width': '20px',
                      'height': '20px',
                      'animation-name': 'spark-rotate',
                      'animation-duration': '14s',
                      'animation-timing-function': 'linear',
                      'animation-iteration-count': 'infinite',
                      'transform-origin': 'center center',
                    },
                  ),
                  _el(
                    'span',
                    id: 'live_orb',
                    attrs: const {'class': 'live-orb'},
                    style: const {
                      'display': 'inline-block',
                      'width': '24px',
                      'height': '24px',
                      'border-top-left-radius': '9999px',
                      'border-top-right-radius': '9999px',
                      'border-bottom-right-radius': '9999px',
                      'border-bottom-left-radius': '9999px',
                      'background-image':
                          'radial-gradient(circle at 35% 30%, rgb(220, 233, 255) 0%, rgb(59, 117, 232) 100%)',
                      'animation-name': 'live-haze-pulse',
                      'animation-duration': '2.8s',
                      'animation-timing-function': 'ease-in-out',
                      'animation-iteration-count': 'infinite',
                    },
                  ),
                  _el(
                    'span',
                    id: 'tutor_label',
                    style: const {'display': 'inline-block', 'color': 'rgb(232, 234, 237)', 'font-size': '14px'},
                    kids: const ['Gemini Study Tutor'],
                  ),
                ],
              ),
              _el(
                'div',
                id: 'modal_overlay',
                style: const {
                  'display': 'none',
                  'position': 'absolute',
                  'left': '0px',
                  'top': '0px',
                  'right': '0px',
                  'bottom': '0px',
                  'background-color': 'rgba(0, 0, 0, 0.5)',
                },
                states: const {
                  'modal_toggle:checked': {
                    'style': {'display': 'block'},
                  },
                },
                kids: [
                  _el(
                    'div',
                    id: 'modal_box',
                    style: const {'display': 'block', 'background-color': 'rgb(255, 255, 255)', 'padding': '24px'},
                    kids: const ['Modal Content'],
                  ),
                ],
              ),
            ],
          ),
        ],
      );

      final out = _emitOne(
        root,
        id: 'dev39_repro',
        stateIndex: const {
          'modal_toggle:checked': ['modal_toggle', 'modal_overlay'],
        },
        keyframes: const {
          'spark-rotate': [
            {'offset': 0.0, 'style': {'transform': 'rotate(0deg) scale(1)'}},
            {'offset': 0.5, 'style': {'transform': 'rotate(180deg) scale(1.06)'}},
            {'offset': 1.0, 'style': {'transform': 'rotate(360deg) scale(1)'}},
          ],
          'live-haze-pulse': [
            {
              'offset': 0.0,
              'style': {
                'transform': 'scale(0.95)',
                'box-shadow': 'rgba(168, 199, 250, 0.45) 0px 0px 18px inset',
              },
            },
            {
              'offset': 0.5,
              'style': {
                'transform': 'scale(1.05)',
                'box-shadow': 'rgba(208, 226, 255, 0.65) 0px 0px 26px inset',
              },
            },
            {
              'offset': 1.0,
              'style': {
                'transform': 'scale(0.95)',
                'box-shadow': 'rgba(168, 199, 250, 0.45) 0px 0px 18px inset',
              },
            },
          ],
        },
      );

      expect(out.violations, isEmpty, reason: 'IR violations: ${out.violations}');
      _expectNoUndefinedPrivateClasses(out.screen);
      _expectAllAnimTracksUsed(out.screen);

      // Must NOT emit ConstantTween<dynamic>(const DecoratedBox(...)) or
      // TweenSequence<dynamic> for the empty orb's inset shadow animation.
      expect(out.screen, isNot(contains('TweenSequence<dynamic>')));
      expect(out.screen, isNot(contains('ConstantTween<dynamic>(const DecoratedBox')));
      expect(out.screen, contains('TweenSequence<Decoration>'));
      expect(out.screen, contains('DecorationTween('));

      // Root ListenableBuilder must remain in the screen build method rather
      // than being swallowed into an *Anim widget class.
      final animClassIdx = out.screen.indexOf('Anim extends StatelessWidget');
      expect(animClassIdx, isPositive, reason: 'Expected keyframe *Anim classes to be emitted');
      final screenBuild = out.screen.substring(0, animClassIdx);
      expect(screenBuild, contains('ListenableBuilder('));
      final animSection = out.screen.substring(animClassIdx);
      expect(animSection, isNot(contains('Modal Content')));
      expect(animSection, isNot(contains('ListenableBuilder(')));
    });

    test('nested animated parent and child keep separate tracks without shadowing or unused fields', () {
      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'block', 'width': '600px', 'height': '400px'},
        kids: [
          _el(
            'div',
            id: 'outer_pulse',
            style: const {
              'display': 'flex',
              'align-items': 'center',
              'justify-content': 'center',
              'width': '80px',
              'height': '80px',
              'animation-name': 'outer-fade',
              'animation-duration': '2s',
              'animation-iteration-count': 'infinite',
            },
            kids: [
              _el(
                'svg',
                id: 'inner_spark',
                svg: sparkSvg,
                style: const {
                  'display': 'block',
                  'width': '24px',
                  'height': '24px',
                  'animation-name': 'spark-rotate',
                  'animation-duration': '10s',
                  'animation-iteration-count': 'infinite',
                },
              ),
            ],
          ),
        ],
      );

      final out = _emitOne(
        root,
        id: 'nested_anims',
        keyframes: const {
          'outer-fade': [
            {'offset': 0.0, 'style': {'opacity': '0.6'}},
            {'offset': 0.5, 'style': {'opacity': '1'}},
            {'offset': 1.0, 'style': {'opacity': '0.6'}},
          ],
          'spark-rotate': [
            {'offset': 0.0, 'style': {'transform': 'rotate(0deg)'}},
            {'offset': 1.0, 'style': {'transform': 'rotate(360deg)'}},
          ],
        },
      );

      expect(out.violations, isEmpty, reason: 'IR violations: ${out.violations}');
      _expectNoUndefinedPrivateClasses(out.screen);
      _expectAllAnimTracksUsed(out.screen);
      expect(out.screen, contains('Opacity('));
      expect(out.screen, contains('Transform.rotate('));
    });

    test('childless element gaining inset box-shadow on :hover merges cleanly as DecoratedBox decoration', () {
      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'block', 'width': '400px', 'height': '200px'},
        kids: [
          _el(
            'span',
            id: 'orb_hover',
            style: const {
              'display': 'inline-block',
              'width': '32px',
              'height': '32px',
              'border-top-left-radius': '9999px',
              'border-top-right-radius': '9999px',
              'border-bottom-right-radius': '9999px',
              'border-bottom-left-radius': '9999px',
              'background-image': 'radial-gradient(circle, rgb(120, 170, 255) 0%, rgb(30, 64, 175) 100%)',
            },
            states: const {
              'orb_hover:hover': {
                'style': {'box-shadow': 'rgba(208, 226, 255, 0.7) 0px 0px 20px inset'},
              },
            },
          ),
        ],
      );

      final out = _emitOne(
        root,
        id: 'hover_inset_leaf',
        stateIndex: const {
          'orb_hover:hover': ['orb_hover'],
        },
      );

      expect(out.violations, isEmpty, reason: 'IR violations: ${out.violations}');
      _expectNoUndefinedPrivateClasses(out.screen);
      expect(out.screen + out.styles, contains('InnerShadow('));
    });
  });

  group('Wave 17-Hotfix Regression 2: Extraction rollback never leaves dangling inner Ref.call', () {
    test('rolled-back outer component exposing shadowed inner <details> widget never drops inner class', () {
      // Mirrors DEV 44: two instances of a component-annotated `WorkspaceRail`
      // where one instance has an extra optional slot (exercising `condHistory`
      // and post-extraction rollback / slot alignment) while the other contains
      // an interactive `<details>` folder whose body is extracted as a separate
      // `_Def` and rendered in both arms of `Offstage` / open ternary.
      Map<String, dynamic> noteRow(String id, String title, String meta, {bool badge = false}) => _el(
        'a',
        id: id,
        attrs: const {'href': '#editor', 'class': 'note-link'},
        style: const {
          'display': 'flex',
          'flex-direction': 'row',
          'justify-content': 'space-between',
          'align-items': 'center',
          'padding': '6px 8px',
          'border-top-left-radius': '6px',
          'border-top-right-radius': '6px',
          'border-bottom-right-radius': '6px',
          'border-bottom-left-radius': '6px',
          'background-color': 'rgba(0, 0, 0, 0)',
          'color': 'rgb(203, 213, 225)',
        },
        states: {
          '$id:hover': const {
            'style': {'background-color': 'rgb(30, 41, 59)'},
          },
        },
        kids: [
          _el('span', id: '${id}_t', style: const {'display': 'inline-block', 'font-size': '12px'}, kids: [title]),
          if (badge)
            _el(
              'span',
              id: '${id}_b',
              attrs: const {'class': 'gold-pr-medal'},
              style: const {
                'display': 'inline-block',
                'padding': '2px 6px',
                'background-color': 'rgb(245, 158, 11)',
                'color': 'rgb(15, 23, 42)',
                'font-size': '10px',
              },
              kids: const ['PR'],
            )
          else
            _el('span', id: '${id}_m', style: const {'display': 'inline-block', 'font-size': '11px'}, kids: [meta]),
        ],
      );

      Map<String, dynamic> folderDetails(String id, String label, String count, List<Map<String, dynamic>> items) => _el(
        'details',
        id: id,
        attrs: const {'class': 'folder-group', 'open': ''},
        style: const {'display': 'block', 'margin-bottom': '6px'},
        states: {
          '$id:not(:open)': const {
            'style': {'display': 'block'},
          },
        },
        kids: [
          _el(
            'summary',
            id: '${id}_sum',
            attrs: const {'class': 'folder-summary'},
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'justify-content': 'space-between',
              'padding': '4px 6px',
              'cursor': 'pointer',
              'color': 'rgb(226, 232, 240)',
            },
            kids: [
              _el('span', id: '${id}_lbl', style: const {'display': 'inline-block', 'font-size': '13px'}, kids: [label]),
              _el('span', id: '${id}_cnt', style: const {'display': 'inline-block', 'font-size': '11px'}, kids: [count]),
            ],
          ),
          _el(
            'ul',
            id: '${id}_ul',
            attrs: const {'class': 'folder-ul'},
            style: const {
              'display': 'block',
              'margin-left': '16px',
              'margin-top': '4px',
              'padding': '6px',
              'background-color': 'rgb(15, 23, 42)',
            },
            states: {
              '$id:not(:open)': const {
                'style': {'display': 'none', 'margin-left': '0px', 'margin-top': '0px'},
              },
            },
            kids: items,
          ),
        ],
      );

      Map<String, dynamic> railCard(String prefix, {required bool withExtraHeader, required bool withMedal}) => _el(
        'div',
        id: '${prefix}_rail',
        attrs: const {'class': 'slate-card'},
        component: const {'name': 'LibraryRailCard', 'sourceModule': 'App.tsx'},
        style: const {
          'display': 'block',
          'padding': '14px',
          'background-color': 'rgb(17, 24, 39)',
          'margin-bottom': '12px',
        },
        kids: [
          if (withExtraHeader)
            _el(
              'div',
              id: '${prefix}_hdr',
              attrs: const {'class': 'rail-header'},
              style: const {'display': 'block', 'padding-bottom': '8px', 'color': 'rgb(148, 163, 184)'},
              kids: const ['WORKSPACE FOLDERS'],
            ),
          folderDetails(
            '${prefix}_f1',
            '01 · Architecture Specs',
            '4',
            [
              noteRow('${prefix}_n1', 'Nested Tag Taxonomies', '3h ago'),
              noteRow('${prefix}_n2', 'Grid Cadence Notes', 'Yesterday'),
            ],
          ),
          folderDetails(
            '${prefix}_f2',
            '02 · Training & Lab Logs',
            '9',
            [
              noteRow('${prefix}_n3', 'Upper Hypertrophy Block', 'Today', badge: withMedal),
              noteRow('${prefix}_n4', 'Squat Session Telemetry', '2d ago'),
              noteRow('${prefix}_n5', 'Recovery Interval Log', '4d ago'),
              noteRow('${prefix}_n6', 'Mobility Warmup Protocol', '1w ago'),
            ],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'body',
        style: const {
          'display': 'block',
          'width': '1200px',
          'min-height': '800px',
          'background-color': 'rgb(10, 14, 24)',
        },
        kids: [
          _el(
            'div',
            id: 'layout',
            style: const {'display': 'flex', 'flex-direction': 'row', 'gap': '20px', 'padding': '16px'},
            kids: [
              _el(
                'aside',
                id: 'desktop_aside',
                style: const {'display': 'block', 'width': '320px'},
                ranges: const [
                  {'min': 0, 'max': 1023, 'style': {'display': 'none'}},
                  {'min': 1024, 'style': {'display': 'block', 'width': '320px'}},
                ],
                kids: [railCard('d', withExtraHeader: true, withMedal: false)],
              ),
              _el(
                'aside',
                id: 'mobile_aside',
                style: const {'display': 'none'},
                ranges: const [
                  {'min': 0, 'max': 1023, 'style': {'display': 'block', 'width': '360px'}},
                  {'min': 1024, 'style': {'display': 'none'}},
                ],
                kids: [railCard('m', withExtraHeader: false, withMedal: true)],
              ),
            ],
          ),
        ],
      );

      final out = _emitOne(
        root,
        id: 'dev44_repro',
        widths: const [
          {'width': 390, 'height': 844},
          {'width': 1200, 'height': 800},
        ],
        stateIndex: const {
          'd_f1:not(:open)': ['d_f1', 'd_f1_ul'],
          'd_f2:not(:open)': ['d_f2', 'd_f2_ul'],
          'm_f1:not(:open)': ['m_f1', 'm_f1_ul'],
          'm_f2:not(:open)': ['m_f2', 'm_f2_ul'],
          'd_n1:hover': ['d_n1'],
          'd_n2:hover': ['d_n2'],
          'd_n3:hover': ['d_n3'],
          'd_n4:hover': ['d_n4'],
          'd_n5:hover': ['d_n5'],
          'd_n6:hover': ['d_n6'],
          'm_n1:hover': ['m_n1'],
          'm_n2:hover': ['m_n2'],
          'm_n3:hover': ['m_n3'],
          'm_n4:hover': ['m_n4'],
          'm_n5:hover': ['m_n5'],
          'm_n6:hover': ['m_n6'],
        },
      );

      expect(out.violations, isEmpty, reason: 'IR violations: ${out.violations}');
      _expectNoUndefinedPrivateClasses(out.screen);
      expect(out.screen, contains('02 · Training & Lab Logs'));
      expect(out.screen, contains('Upper Hypertrophy Block'));
    });

    test('nested component rollback with non-primary shadowed inner def preserves valid definitions', () {
      // Directly forces an outer multi-instance component whose 2nd instance
      // contains a large unique extracted child (`force` via component name)
      // while the outer component fails uniform slot/shape extraction or rolls
      // back, verifying zero dangling calls to any pruned inner `_Def`.
      Map<String, dynamic> uniquePanel(String id, String heading, List<String> rows) => _el(
        'div',
        id: id,
        component: const {'name': 'UniqueInnerPanel', 'sourceModule': 'App.tsx'},
        style: const {
          'display': 'block',
          'padding': '12px',
          'background-color': 'rgb(24, 24, 27)',
          'border-top-left-radius': '8px',
          'border-top-right-radius': '8px',
          'border-bottom-right-radius': '8px',
          'border-bottom-left-radius': '8px',
        },
        kids: [
          _el('div', id: '${id}_h', style: const {'display': 'block', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'}, kids: [heading]),
          for (var i = 0; i < rows.length; i++)
            _el(
              'div',
              id: '${id}_r$i',
              style: const {'display': 'flex', 'justify-content': 'space-between', 'padding': '4px 0px', 'color': 'rgb(200, 200, 210)'},
              kids: [
                _el('span', id: '${id}_r${i}_a', style: const {'display': 'inline-block'}, kids: [rows[i]]),
                _el('span', id: '${id}_r${i}_b', style: const {'display': 'inline-block'}, kids: ['#$i']),
              ],
            ),
        ],
      );

      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'block', 'width': '1000px', 'height': '600px'},
        kids: [
          _el(
            'section',
            id: 'card_1',
            component: const {'name': 'OuterShell', 'sourceModule': 'App.tsx'},
            style: const {'display': 'block', 'padding': '16px', 'background-color': 'rgb(15, 23, 42)'},
            kids: [
              _el('div', id: 'c1_title', style: const {'display': 'block', 'color': 'rgb(255, 255, 255)'}, kids: const ['Primary Shell']),
              _el('div', id: 'c1_extra', style: const {'display': 'block', 'color': 'rgb(148, 163, 184)'}, kids: const ['Optional Banner']),
              uniquePanel('inner_a', 'Alpha Metrics', const ['Metric A1', 'Metric A2', 'Metric A3', 'Metric A4']),
            ],
          ),
          _el(
            'section',
            id: 'card_2',
            component: const {'name': 'OuterShell', 'sourceModule': 'App.tsx'},
            style: const {'display': 'block', 'padding': '16px', 'background-color': 'rgb(15, 23, 42)'},
            kids: [
              _el('div', id: 'c2_title', style: const {'display': 'block', 'color': 'rgb(255, 255, 255)'}, kids: const ['Secondary Shell']),
              _el(
                'details',
                id: 'c2_det',
                attrs: const {'open': ''},
                style: const {'display': 'block'},
                states: const {
                  'c2_det:not(:open)': {
                    'style': {'display': 'block'},
                  },
                },
                kids: [
                  _el('summary', id: 'c2_sum', style: const {'display': 'block', 'color': 'rgb(255, 255, 255)'}, kids: const ['Toggle Panel']),
                  _el(
                    'div',
                    id: 'c2_body',
                    style: const {'display': 'block'},
                    states: const {
                      'c2_det:not(:open)': {
                        'style': {'display': 'none'},
                      },
                    },
                    kids: [
                      uniquePanel('inner_b', 'Beta Metrics', const ['Metric B1', 'Metric B2', 'Metric B3', 'Metric B4']),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      );

      final out = _emitOne(
        root,
        id: 'nested_rollback_repro',
        stateIndex: const {
          'c2_det:not(:open)': ['c2_det', 'c2_body'],
        },
      );

      expect(out.violations, isEmpty, reason: 'IR violations: ${out.violations}');
      _expectNoUndefinedPrivateClasses(out.screen);
      expect(out.screen, contains('Alpha Metrics'));
      expect(out.screen, contains('Beta Metrics'));
    });

    test('post-extraction rollback with optional Cond slot exposes shadowed inner def cleanly', () {
      // Triggers `_uniteByComponent` + `_alignOptionalSlotInGroup` (`condHistory`)
      // on `GoldPrMedal` inside a multi-instance `LibraryRail` whose second
      // instance contains a distinct extracted `<details>` folder list. If
      // `_retainUsedWidgets` pruned the inner def before rollback finished, the
      // exposed `Ref.call` would dangle and fail `_expectNoUndefinedPrivateClasses`.
      Map<String, dynamic> medal(String id, {required bool compact}) => _el(
        'span',
        id: id,
        attrs: const {'class': 'gold-pr-medal'},
        component: compact
            ? const {'name': 'GoldPrMedal', 'props': {'compact': true}, 'sourceModule': 'App.tsx'}
            : const {'name': 'GoldPrMedal', 'sourceModule': 'App.tsx'},
        style: const {
          'display': 'inline-flex',
          'flex-direction': 'row',
          'align-items': 'center',
          'gap': '4px',
          'padding': '2px 6px',
          'background-color': 'rgb(245, 158, 11)',
          'color': 'rgb(15, 23, 42)',
        },
        kids: [
          _el('span', id: '${id}_icon', style: const {'display': 'inline-block', 'font-size': '11px'}, kids: const ['★']),
          if (!compact)
            _el('span', id: '${id}_lbl', style: const {'display': 'inline-block', 'font-size': '11px'}, kids: const ['PR']),
        ],
      );

      Map<String, dynamic> folderList(String prefix, List<String> titles, {required bool extraRow}) => _el(
        'ul',
        id: '${prefix}_folder_ul',
        attrs: const {'class': 'folder-ul'},
        component: const {'name': 'FolderUlPanel', 'sourceModule': 'App.tsx'},
        style: const {
          'display': 'block',
          'padding': '8px',
          'background-color': 'rgb(15, 23, 42)',
        },
        states: {
          '${prefix}_det:not(:open)': const {
            'style': {'display': 'none'},
          },
        },
        kids: [
          for (var i = 0; i < titles.length; i++)
            _el(
              'li',
              id: '${prefix}_li_$i',
              style: const {
                'display': 'flex',
                'justify-content': 'space-between',
                'padding': '6px 8px',
                'color': 'rgb(226, 232, 240)',
              },
              kids: [
                _el('span', id: '${prefix}_t_$i', style: const {'display': 'inline-block'}, kids: [titles[i]]),
                medal('${prefix}_m_$i', compact: true),
              ],
            ),
          if (extraRow)
            _el(
              'li',
              id: '${prefix}_li_extra',
              style: const {
                'display': 'flex',
                'justify-content': 'space-between',
                'padding': '6px 8px',
                'background-color': 'rgb(30, 41, 59)',
                'color': 'rgb(248, 250, 252)',
              },
              kids: [
                _el('span', id: '${prefix}_t_extra', style: const {'display': 'inline-block'}, kids: const ['Extra Lab Note']),
                _el('span', id: '${prefix}_d_extra', style: const {'display': 'inline-block'}, kids: const ['Now']),
              ],
            ),
        ],
      );

      Map<String, dynamic> rail(String prefix, {required bool extraRow}) => _el(
        'div',
        id: '${prefix}_rail',
        attrs: const {'class': 'library-rail'},
        component: const {'name': 'LibraryRailContent', 'sourceModule': 'App.tsx'},
        style: const {'display': 'block', 'padding': '12px', 'background-color': 'rgb(17, 24, 39)'},
        kids: [
          _el(
            'details',
            id: '${prefix}_det',
            attrs: const {'open': ''},
            style: const {'display': 'block'},
            states: {
              '${prefix}_det:not(:open)': const {
                'style': {'display': 'block'},
              },
            },
            kids: [
              _el(
                'summary',
                id: '${prefix}_sum',
                style: const {'display': 'block', 'padding': '4px', 'color': 'rgb(255, 255, 255)'},
                kids: const ['02 · Training & Lab Logs'],
              ),
              folderList(
                prefix,
                const ['Upper Hypertrophy', 'Squat Telemetry', 'Recovery Intervals', 'Mobility Warmup'],
                extraRow: extraRow,
              ),
            ],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'block', 'width': '1200px', 'height': '800px', 'background-color': 'rgb(10, 14, 24)'},
        kids: [
          medal('top_m1', compact: false),
          medal('top_m2', compact: false),
          rail('r1', extraRow: false),
          rail('r2', extraRow: true),
        ],
      );

      final out = _emitOne(
        root,
        id: 'dev44_cond_rollback',
        stateIndex: const {
          'r1_det:not(:open)': ['r1_det', 'r1_folder_ul'],
          'r2_det:not(:open)': ['r2_det', 'r2_folder_ul'],
        },
      );

      expect(out.violations, isEmpty, reason: 'IR violations: ${out.violations}');
      _expectNoUndefinedPrivateClasses(out.screen);
      expect(out.screen, contains('Upper Hypertrophy'));
      expect(out.screen, contains('Extra Lab Note'));
    });
  });
}
