import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

typedef Json = Map<String, dynamic>;
Json element(
  String id,
  String tag, {
  Json attrs = const {},
  Json style = const {},
  List<Json> kids = const [],
  Json extra = const {},
}) => {
  'id': id,
  'tag': tag,
  'attrs': attrs,
  'style': {'display': 'block', ...style},
  'children': kids,
  ...extra,
};
Page page(List<Json> children, {String id = 'sample', Json extra = const {}}) => Page.fromJson({
  'format': 'h2f.page/3',
  'root': element(
    'root',
    'body',
    style: {'display': 'flex', 'flex-direction': 'column', 'width': '320px'},
    kids: children,
  ),
  ...extra,
}, id: id);
(Emitted, String) emit(List<Page> pages, [Options options = const Options(webLinks: false, foldRepeats: true)]) {
  final dir = Directory.systemTemp.createTempSync('abc_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final result = emitPagesDetailed(pages, dir.path, options);
  return (result, result.files.where((f) => f.endsWith('.dart')).map((f) => File(f).readAsStringSync()).join('\n'));
}

const dark = 'scheme:dark';
const square = {'width': '40px', 'height': '40px'};

void main() {
  test('only absent and explicit supported page formats decode', () {
    Page parse(Object? format) => Page.fromJson({
      if (format != null) 'format': format,
      'root': {'tag': 'main'},
    }, id: 'v');
    for (final v in [null, 2, 'h2f.page/1', 'h2f.page/2', 'h2f.page/3']) {
      expect(parse(v).root.tag, 'main');
    }
    for (final v in ['h2f.page/999', 'h2f.page/2.1', 'other/3', 3]) {
      expect(() => parse(v), throwsFormatException);
    }
  });
  test('injected inputs preserve ratio-only pictures, hooks and original tag', () {
    final p = Page.fromJson(
      {
        'root': {
          'tag': 'div',
          'hook': {
            'tag': 'icon',
            'attrs': {'name': 'bell', 'size': 19},
          },
        },
        'pictures': {
          'poster': {'aspectRatio': 1.6},
        },
      },
      id: 'resources',
      resources: const PageResources(
        pictures: {'plate': PictureResource(aspectRatio: 1.1, kind: 'map')},
        fonts: [],
      ),
    );
    expect(p.pictures, isEmpty);
    expect(p.atWidth(750).aspectRatios, {'poster': 1.6, 'plate': 1.1});
    expect(p.root.tag, 'icon');
    expect(p.root.originalTag, 'div');
    expect(p.root.hostHook!.attrs['size'], 19);
    expect(Node.fromJson(p.root.toJson(), null).hostHook!.kind, 'icon');
    expect(p.fonts, isEmpty);
    final injected = Page.fromJson({
      'resources': {
        'fonts': [],
        'pictures': {
          'hero': {'ratio': 2},
        },
      },
      'root': {'tag': 'img'},
    }, id: 'r');
    expect(injected.aspectRatios['hero'], 2);
  });
  test('explicit picture files are registered and copied without directory discovery', () {
    final dir = Directory.systemTemp.createTempSync('resources_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final src = File('${dir.path}/source-name.png')..writeAsBytesSync([1, 2, 3]);
    final p = page(
      [
        element('map', 'img', style: square, attrs: {'src': 'picture:here'}),
      ],
      extra: {
        'resources': {
          'pictures': {
            'here': {'sourcePath': src.path, 'kind': 'map', 'width': 40, 'height': 40},
          },
        },
      },
    );
    final converted = writePackage([p], '${dir.path}/pkg', name: 'map_example');
    expect(converted.pictures, 1);
    expect(File('${dir.path}/pkg/assets/pictures/source-name.png').readAsBytesSync(), [1, 2, 3]);
    expect(converted.emitted.manifest.pictures.every((p) => p.kind == 'map'), isTrue);
    expect(File('${dir.path}/pkg/lib/src/tokens.dart').readAsStringSync(), contains("'here': 'source-name.png'"));
  });
  test('RTL logical sides stay recoverable across bands and states', () {
    final p = page([
      element(
        'edge',
        'div',
        attrs: {'dir': 'rtl'},
        style: {
          'padding-inline-start': '18px',
          'padding-inline-end': '5px',
          'margin-inline-start': '2px',
          'inset-inline-end': '3px',
          'border-inline-start-width': '4px',
          'border-inline-start-style': 'solid',
          'border-inline-start-color': 'red',
          'writing-mode': 'horizontal-tb',
        },
        extra: {
          'ranges': [
            {
              'min': 450,
              'style': {'padding-inline-start': '21px'},
            },
          ],
          'states': {
            dark: {
              'style': {'margin-inline-end': '11px'},
            },
          },
        },
      ),
    ]);
    final n = p.elements.last;
    expect(n.style, contains('padding-inline-start'));
    expect(n.style, isNot(contains('padding-right')));
    expect(n['padding-right'], '18px');
    expect(n['left'], '3px');
    expect(n['border-right-width'], '4px');
    expect(n.ranges.single.style, contains('padding-inline-start'));
    expect(n.states[dark]!.style, contains('margin-inline-end'));
    final wide = p.inState(dark).atWidth(500).elements.last;
    expect(wide['padding-right'], '21px');
    expect(wide['margin-left'], '11px');
    // The layout inset combines 18px padding with the 4px right border.
    expect(emit([p]).$2, contains('left: 5, right: 22'));
  });
  test('logical border thickness and insets follow the inherited vertical inline axis', () {
    final root = Node.fromJson(
      element(
        'p',
        'div',
        style: {'writing-mode': 'vertical-rl', 'direction': 'rtl'},
        kids: [
          element(
            'child',
            'div',
            style: {'border-inline-start-width': '3px', 'inset-inline-end': '10px', 'inline-size': '48px'},
          ),
        ],
      ),
      null,
    );
    final child = root.elementKids.single;
    expect(child['border-bottom-width'], '3px');
    expect(child['top'], '10px');
    expect(child['height'], '48px');
  });
  test('typed slot bindings round trip, coexist with legacy slots and reject executable references', () {
    final p = page([
      element(
        'tabs',
        'div',
        extra: {
          'hostSlot': {
            'owner': 'shell',
            'role': 'tab',
            'params': {
              'title': "It's new",
              'active': {'ref': 'isActive'},
            },
            'actionId': 'onSelect',
          },
          'hostRepeat': {
            'collection': 'tabs',
            'itemVar': 'i',
            'countExpr': 'tabs.length',
            'itemId': 'tabs[i].id',
            'selectionPredicate': 'selected == i',
            'templateRef': 'buildTab',
            'measuredBy': 'keys',
          },
        },
      ),
      element(
        'legacy',
        'div',
        extra: {
          'slotExpr': "Text('old')",
          'slotLoop': {'var': 'j', 'count': '2'},
        },
      ),
    ]);
    final round = Node.fromJson(p.root.toJson(), null).elementKids.first;
    expect(round.hostSlot!.role, 'tab');
    expect(round.hostRepeat!.measuredBy, 'keys');
    final source = emit([p]).$2;
    for (final s in [
      'shell.buildTab(context',
      'tabs.length',
      'tabs[i].id',
      'selected == i',
      'keys[i]',
      'onTap: onSelect',
      "Text('old')",
    ]) {
      expect(source, contains(s));
    }
    expect(
      () => emit([
        page([
          element(
            'x',
            'div',
            extra: {
              'hostSlot': {'role': 'foo(); bad()'},
            },
          ),
        ]),
      ]),
      throwsFormatException,
    );
  });
  test('conic zero preserves both first-stop boundaries including older 0px', () {
    for (final unit in ['0', '0deg', '0px']) {
      final source = emit([
        page([
          element(
            'ring',
            'div',
            style: {...square, 'background-image': 'conic-gradient(#CF4500 $unit 33%, #F2F2F1 33% 100%)'},
          ),
        ]),
      ]).$2;
      expect(source, contains('SweepGradient('));
      expect(source, contains('0xFFCF4500'));
      expect(source, contains('0.33'));
    }
  });
  test('paint nonzero outline outside box with the outer radius and author offset', () {
    final code = emit([
      page([
        element(
          'outline',
          'div',
          style: {
            ...square,
            'outline-width': '2px',
            'outline-offset': '3px',
            'outline-style': 'solid',
            'outline-color': '#aabbcc',
            'border-top-left-radius': '6px',
          },
        ),
      ]),
    ]).$2;
    expect(code, contains('0xFFAABBCC'));
    expect(code, contains('left: -5'));
    expect(code, contains('circular(11)'));
    expect(code, contains('Positioned.fill('));
  });
  test('typed options preserve values, disabled flag, choice and unsupported multiple diagnostic', () {
    final (result, source) = emit([
      page([
        element(
          'plan',
          'select',
          attrs: {'multiple': ''},
          style: {...square},
          extra: {
            'accessibleName': 'Plan choice',
            'accessibleDescription': 'Pick one plan',
            'control': {
              'kind': 'select',
              'value': 'b',
              'selectedLabel': 'Test',
              'options': [
                {'label': 'Test', 'value': 'a', 'disabled': true},
                {'label': 'Test', 'value': 'b', 'selected': true},
              ],
            },
          },
        ),
      ]),
    ]);
    final main = File(result.files.first).readAsStringSync();
    expect(main, contains("label: 'Plan choice'"));
    expect(main, contains("hint: 'Pick one plan'"));
    expect(main, contains("value: 'a'"));
    expect(main, contains("value: 'b'"));
    expect(main, contains("disabled: true"));
    expect(main, contains('initialIndex: 1'));
    expect(main, contains("import 'package:css_box/runtime.dart';"));
    expect(source, isNot(contains('class HtmlSelectOption')));
    final multiple = result.manifest.diagnostics.where(
      (d) => d.property == 'multiple' || d.message.contains('multiple select'),
    );
    expect(multiple.single.nodeId, 'plan');
    expect(multiple.single.property, 'multiple');
    expect(result.manifest.runtimeCapabilities.usesFormControls, isTrue);
    expect(result.manifest.runtimeCapabilities.usesCssBoxRuntime, isTrue);
    expect(result.manifest.runtimeCapabilities.usesMaterial, isTrue);

    // Standalone runtime (`useCssBoxRuntime: false`) still bundles form_controls.dart.
    final (legacyResult, legacySource) = emit([
      page([
        element(
          'plan',
          'select',
          attrs: {'multiple': ''},
          style: {...square},
          extra: {
            'accessibleName': 'Plan choice',
            'accessibleDescription': 'Pick one plan',
            'control': {
              'kind': 'select',
              'value': 'b',
              'selectedLabel': 'Test',
              'options': [
                {'label': 'Test', 'value': 'a', 'disabled': true},
                {'label': 'Test', 'value': 'b', 'selected': true},
              ],
            },
          },
        ),
      ]),
    ], const Options(webLinks: false, useCssBoxRuntime: false));
    expect(legacySource, contains('class HtmlSelectOption'));
    expect(
      legacyResult.manifest.declarations.any((d) => d.name == 'HtmlSelectOption' && d.module == 'form_controls.dart'),
      isTrue,
    );
  });
  test('progress and svg retain width by dark overrides and full metadata without host style changes', () {
    Json part(String color) => {
      'progress-value': {
        'style': {'background-color': color},
      },
      'progress-bar': {
        'style': {'border-top-left-radius': '8px', 'background-color': '#ffccdd'},
      },
    };
    String svg(String color) =>
        '<svg width="24" height="20"><path fill="$color" d="M0 0h10v10Z"/><text font-family="Chart" fill="currentColor">Hi</text></svg>';
    final p = page(
      [
        element(
          'progress',
          'progress',
          style: {'width': '160px', 'height': '16px'},
          extra: {
            'parts': part('#ff0000'),
            'control': {'kind': 'progress', 'value': 0.3},
            'states': {
              dark: {'parts': part('#ffff00')},
            },
            'ranges': [
              {
                'min': 450,
                'parts': part('#0000ff'),
                'vars': {'color': '--wide'},
                'control': {'kind': 'progress', 'value': 0.4},
                'states': {
                  dark: {
                    'parts': part('#00ff00'),
                    'vars': {'color': '--wideDark'},
                    'control': {'kind': 'progress', 'value': 0.8},
                  },
                },
              },
            ],
          },
        ),
        element(
          'art',
          'svg',
          style: square,
          extra: {
            'svg': svg('#112233'),
            'ranges': [
              {
                'min': 450,
                'states': {
                  dark: {'svg': svg('#abcdef')},
                },
              },
            ],
          },
        ),
      ],
      extra: {
        'stateIndex': {
          dark: ['progress', 'art'],
        },
      },
    );
    final projected = p.inState(dark).atWidth(500).elements[1];
    final reverse = p.atWidth(500).inState(dark).elements[1];
    expect(reverse.parts, projected.parts);
    expect(reverse.control, projected.control);
    expect(reverse.vars, projected.vars);
    expect(projected.vars['color'], '--wideDark');
    expect(projected.control!['value'], 0.8);
    expect(projected.parts!['progress-value']!['background-color'], '#00ff00');
    expect(p.atWidth(500).elements[1].control!['value'], 0.4);
    final (emitted, source) = emit([p]);
    for (final token in [
      '0xFFFF0000',
      '0xFFFFFF00',
      '0xFF0000FF',
      '0xFF00FF00',
      '0xFFFFCCDD',
      'circular(8)',
      '80%',
      'abcdef',
      '450',
      'isDark',
    ]) {
      expect(source, contains(token));
    }
    final m = emitted.manifest;
    expect(m.glyphs, hasLength(2));
    expect(m.glyphs.any((g) => g.darkKey != null), isTrue);
    expect(m.glyphs.first.usesCurrentColor, isTrue);
    expect(m.glyphs.first.hasFixedColors, isTrue);
    expect(m.fonts.map((f) => f.family), contains('Chart'));
    expect(m.screens.single.hasDarkScheme, isTrue);
    expect(m.runtimeCapabilities.usesCssBoxRuntime, isTrue);
  });
  test('icon custom property is bound to dual-mode colors', () {
    final p = page(
      [
        element(
          'bell',
          'icon',
          style: const {'display': 'inline'},
          attrs: {'name': 'bell', 'color': '#112233'},
          extra: {
            'vars': {'color': '--tone'},
            'states': {
              dark: {
                'attrs': {'color': '#abcdef'},
              },
            },
          },
        ),
      ],
      extra: {
        'stateIndex': {
          dark: ['bell'],
        },
        'tokens': {'--tone': '#112233'},
        'darkTokens': {'--tone': '#abcdef'},
      },
    );
    p.root.style['display'] = 'block';
    final (e, source) = emit([p]);
    expect(source, contains('0xFF112233'));
    expect(source, contains('0xFFABCDEF'));
    expect(source, contains('_Colors.of(context).tone'));
    expect(e.manifest.icons.map((i) => i.phase), containsAll(['preFactor', 'postFactor']));
  });
  test('manifest keeps immutable usage, font identity, style and unread property diagnostics', () {
    final p = page(
      [
        element(
          'text',
          'div',
          style: {'background-blend-mode': 'multiply', '-webkit-text-stroke': '2px blue', 'cursor': 'auto'},
          extra: {
            'text': {'font-family': 'TestFamily', 'font-weight': '500', 'font-style': 'italic', 'color': 'red'},
          },
          kids: [
            {'text': "pictures('not-real')"},
          ],
        ),
        element('photo', 'img', attrs: {'src': 'picture:hero'}, style: square),
        element('map', 'img', attrs: {'src': 'picture:map-city'}, style: square),
        element('canvas', 'canvas', style: square),
      ],
      extra: {
        'resources': {
          'fonts': [
            {
              'family': 'TestFamily',
              'sourcePath': 'face.ttf',
              'style': 'italic',
              'weight': 500,
              'contentHash': 'digest',
            },
          ],
        },
      },
    );
    final m = emit([p], const Options(splitStyles: true)).$1.manifest;
    expect(m.formatVersion, 'h2f.manifest/2');
    expect(m.compatibleWith, ['h2f.manifest/1']);
    expect(m.fonts.single.contentHash, 'digest');
    expect(m.pictures.where((p) => p.phase == 'postFactor').map((p) => p.kind), containsAll(['photo', 'map']));
    expect(m.screens.single.declaredPictures, unorderedEquals(['hero', 'map-city']));
    expect(m.declarations.any((d) => d.module.endsWith('_styles.dart') && d.hasColor), isTrue);
    expect(
      m.diagnostics.where((d) => d.category == 'unsupported_css').map((d) => d.property),
      unorderedEquals(['-webkit-text-stroke', 'background-blend-mode']),
    );
    expect(m.diagnostics.any((d) => d.nodeId == 'canvas' && d.severity == 'error'), isTrue);
    expect(() => m.screens.single.declaredPictures.clear(), throwsUnsupportedError);
    expect(jsonDecode(jsonEncode(m))['screens'][0]['id'], 'sample');
  });
  test('capability profiles distinguish widget restrictions from app targets', () {
    final p = page([
      element('edit', 'input', style: {'overflow': 'scroll', 'filter': 'blur(4px)', 'animation-name': 'move'}),
      element('nav', 'a', attrs: {'href': '/home'}),
      element('art', 'svg', extra: {'svg': '<svg/>'}),
      element('legacy', 'div', extra: {'slotExpr': 'legacy()'}),
    ]);
    for (final profile in TargetProfile.values) {
      final checks = checkTargetCapabilities(p, profile);
      final widget = profile == TargetProfile.widgetkit || profile == TargetProfile.glance;
      CapabilityStatus status(String feature) => checks.lastWhere((d) => d.feature == feature).status;
      expect(status('input'), widget ? CapabilityStatus.rejected : CapabilityStatus.supported);
      for (final f in ['blur', 'scroll', 'motion', 'action']) {
        expect(status(f), widget ? CapabilityStatus.fallback : CapabilityStatus.supported);
      }
      expect(
        status('legacy_slot'),
        profile == TargetProfile.flutter ? CapabilityStatus.supported : CapabilityStatus.rejected,
      );
    }
  });
  test('physical edges and logical metadata round-trip across width and scheme projections', () {
    final p = page([
      element(
        'card',
        'div',
        style: {'padding-left': '16px'},
        extra: {
          'logicalStyle': {'padding-inline-start': '16px'},
          'uaProperties': ['display'],
          'ranges': [
            {
              'min': 400,
              'style': {'padding-left': '22px'},
              'logicalStyle': {'padding-inline-start': '22px'},
            },
          ],
          'states': {
            dark: {
              'style': {'padding-left': '12px'},
              'logicalStyle': {'padding-inline-start': null},
              'uaProperties': [],
            },
          },
        },
      ),
    ]);
    final n = Node.fromJson(p.root.toJson(), null).elementKids.single;
    expect(n.logicalStyle['padding-inline-start'], n.style['padding-left']);
    expect(n.uaProperties, {'display'});
    expect(n.ranges.single.logicalStyle!['padding-inline-start'], '22px');
    expect(n.states[dark]!.logicalStyle, {'padding-inline-start': null});
    expect(p.atWidth(440).elements.last.logicalStyle['padding-inline-start'], '22px');
    expect(p.inState(dark).elements.last.logicalStyle, isEmpty);
    expect(p.inState(dark).elements.last.uaProperties, isEmpty);
  });
  test('auto direction under RTL follows the first strong character and inherits for neutral content', () {
    for (final (label, side) in [('12 שלום', 'right'), ('12 Hello', 'left'), ('!', 'right')]) {
      final p = page([
        element(
          'outer',
          'div',
          attrs: {'dir': 'rtl'},
          kids: [
            element(
              'auto',
              'div',
              attrs: {'dir': 'auto'},
              style: {'padding-inline-start': '7px'},
              kids: [
                {'text': label},
              ],
            ),
          ],
        ),
      ]);
      expect(p.elements.last['padding-$side'], '7px', reason: label);
    }
  });
  test('logical sides in hand-written IR do not hide injected control dimensions', () {
    final p = page([
      for (final kind in ['checkbox', 'radio', 'email', 'textarea', 'range'])
        element(
          kind,
          kind == 'textarea' ? kind : 'input',
          attrs: {'type': kind},
          extra: {
            'control': {'kind': kind},
          },
          style: {'margin-inline-start': '5px', 'padding-inline-end': '2px', 'inline-size': 'auto'},
        ),
    ]);
    p.root.style['align-items'] = 'flex-start';
    for (final n in p.elements.skip(1)) {
      expect(n['margin-left'], '5px');
      expect(n['width'], 'auto');
    }
    emit([p]);
    for (final n in p.elements.skip(1)) {
      expect(n['width'], endsWith('px'), reason: n.id);
      expect(n['width'], n.style['width'], reason: n.id);
      if (n.id != 'email') expect(n['height'], endsWith('px'), reason: n.id);
    }
  });
  test('auto focus outlines do not produce extra paint', () {
    final (e, source) = emit([
      page([
        element(
          'outline',
          'div',
          style: {...square, 'outline-width': '1px', 'outline-style': 'auto', 'outline-color': '#aabbcc'},
        ),
      ]),
    ]);
    expect(source, isNot(contains('0xFFAABBCC')));
    expect(source, isNot(contains('Positioned.fill(')));
    expect(e.manifest.runtimeCapabilities.usesCssBoxRuntime, isFalse);
  });
  test('host roles, parameters and loop bindings reject reserved and shadowed names', () {
    void invalid({String role = 'buildRow', Json params = const {}, String item = 'i', String collection = 'rows'}) {
      expect(
        () => emit([
          page([
            element(
              'rows',
              'div',
              extra: {
                'hostSlot': {'role': role, 'params': params},
                'hostRepeat': {'itemVar': item, 'collection': collection},
              },
            ),
          ]),
        ]),
        throwsFormatException,
        reason: '$role $params $item $collection',
      );
    }

    for (final word in ['class', 'for', 'switch', 'in', 'return']) {
      invalid(role: word);
      invalid(params: {word: true});
      invalid(item: word);
      invalid(collection: 'model.$word');
    }
    invalid(item: 'context');
    invalid(params: {'index': 2});
  });
  test('SVG paint declarations are handled in markup and unrelated CSS still warns', () {
    final p = page([
      element(
        'drawing',
        'svg',
        style: {
          ...square,
          'fill': 'red',
          'stroke': 'blue',
          'stroke-linecap': 'round',
          'stroke-linejoin': 'round',
          'stroke-width': '2px',
          'background-blend-mode': 'screen',
        },
        extra: {
          'svg': '<svg fill="red" stroke="blue" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M0 0L2 2"/></svg>',
        },
      ),
    ]);
    final m = emit([p]).$1.manifest;
    final warnings = m.diagnostics.where((d) => d.category == 'unsupported_css');
    expect(warnings.map((d) => d.property), ['background-blend-mode']);
  });
  test('hook icons use the reader-resolved CSS color in both schemes', () {
    final p = page(
      [
        for (final (id, raw) in [('bell', 'currentColor'), ('star', 'var(--ink)')])
          element(
            id,
            'span',
            attrs: {'color': 'rgb(18, 52, 86)'},
            style: square,
            extra: {
              'hook': {
                'tag': 'icon',
                'attrs': {'name': id, 'color': raw},
              },
              'states': {
                dark: {
                  'attrs': {'color': 'rgb(171, 205, 239)'},
                },
              },
            },
          ),
      ],
      extra: {
        'stateIndex': {
          dark: ['bell', 'star'],
        },
      },
    );
    final (e, code) = emit([p]);
    expect(code, contains('0xFF123456'));
    expect(code, contains('0xFFABCDEF'));
    expect(File(e.files.first).readAsStringSync(), isNot(contains('DefaultTextStyle.of(context).style.color')));
  });
  test('form runtimes use the package scheme even when a separate screen alone declares dark styles', () {
    for (final request in [false, true]) {
      for (final metadata in <Json>[
        {},
        {
          'darkTokens': {'--ink': 'white'},
        },
        {
          'stateIndex': {
            'scheme:dark': ['other'],
          },
        },
      ]) {
        final hasDark = metadata.isNotEmpty;
        final pages = [
          page([
            element(
              'mail',
              'input',
              attrs: {'type': 'email'},
              extra: {
                'control': {'kind': 'email'},
              },
            ),
          ]),
          page(
            [element('other', 'div', style: square)],
            id: 'second',
            extra: metadata,
          ),
        ];
        // Default css_box runtime: passes `hasDarkStyles: false` only when NO screen in the package has dark styles.
        final runtimePages = request
            ? pages
            : [
                page([
                  element(
                    'plan',
                    'select',
                    style: square,
                    extra: {
                      'control': {
                        'kind': 'select',
                        'value': 'a',
                        'selectedLabel': 'A',
                        'options': [
                          {'label': 'A', 'value': 'a', 'selected': true},
                        ],
                      },
                    },
                  ),
                ]),
                pages[1],
              ];
        final runtimeResult = emit(runtimePages, Options(webLinks: request)).$1;
        expect(runtimeResult.manifest.screens.any((screen) => screen.hasDarkScheme), hasDark);
        final sampleCode = File(runtimeResult.files.singleWhere((s) => s.endsWith('/sample.dart'))).readAsStringSync();
        expect(sampleCode.contains('hasDarkStyles: false'), !hasDark);

        // Standalone runtime (`useCssBoxRuntime: false`): sets `const _hasDarkStyles` in the bundled runtime file.
        final legacyResult = emit(pages, Options(webLinks: request, useCssBoxRuntime: false)).$1;
        final file = legacyResult.files.singleWhere(
          (s) => s.endsWith(request ? '/html_request.dart' : '/form_controls.dart'),
        );
        expect(File(file).readAsStringSync(), contains('const _hasDarkStyles = $hasDark;'));
      }
    }
  });
  test('currentColor icons read the ambient text color at build time', () {
    final (emitted, _) = emit([
      page([
        element('bell', 'icon', attrs: {'name': 'bell', 'color': 'currentColor'}, style: square),
      ]),
    ]);
    final code = File(emitted.files.first).readAsStringSync();
    expect(code, contains('Builder('));
    expect(code, contains('DefaultTextStyle.of(context).style.color'));
  });
  test('text run reads, UA defaults and hints stay quiet while dropped clip shapes warn', () {
    const text = {
      'text-shadow': '1px 1px 2px red',
      'font-variant-numeric': 'tabular-nums',
      'font-feature-settings': '"liga" 0',
      'font-variation-settings': '"wght" 500',
    };
    const shapes = ['circle(50%)', 'ellipse(50% 30%)', 'path("M0 0L10 10Z")'];
    final p = page([
      element(
        'copy',
        'div',
        style: {
          ...text,
          'flex-shrink': '0',
          'will-change': 'opacity',
          '-webkit-font-smoothing': 'antialiased',
          '-moz-osx-font-smoothing': 'grayscale',
          'ua-hint': 'on',
        },
        extra: {
          'text': text,
          'uaProperties': ['ua-hint'],
        },
        kids: [
          {'text': 'Hello'},
        ],
      ),
      element('chart', 'svg', style: {...square, 'overflow': 'hidden'}, extra: {'svg': '<svg/>'}),
      element(
        'browser',
        'div',
        style: {...square, 'clip-path': 'circle(25%)'},
        extra: {
          'uaProperties': ['clip-path'],
        },
      ),
      for (final shape in shapes)
        element(shape, 'div', style: {...square, 'clip-path': shape, 'background-color': 'red'}),
    ]);
    final m = emit([p]).$1.manifest;
    final warnings = m.diagnostics.where((d) => d.category == 'unsupported_css');
    expect(warnings.map((d) => d.property), everyElement('clip-path'));
    expect(warnings.map((d) => d.nodeId), unorderedEquals(shapes));
    for (final w in warnings) {
      expect(w.message, contains(w.nodeId));
      expect(w.fallback, 'ignored');
    }
  });
  test('screen-local font feature constants appear in the declaring styles module', () {
    final p = page([
      for (final tabular in [false, true])
        element(
          'copy$tabular',
          'div',
          extra: {
            'text': {'letter-spacing': '1px', if (tabular) 'font-variant-numeric': 'tabular-nums'},
          },
          kids: [
            {'text': 'Hello'},
          ],
        ),
    ]);
    final (e, code) = emit([p], const Options(splitStyles: true));
    for (final name in ['noLigatures', 'tabularNoLigatures']) {
      expect(code, contains('const $name ='));
      final d = e.manifest.declarations.singleWhere((d) => d.name == name);
      expect(d.module, endsWith('_styles.dart'));
      expect(d.isConst, isTrue);
    }
  });
}
