part of 'emitter.dart';

// The read set is shared by projections of one source node and reset at lower().
// Asset uses therefore follow a node through the width/state cache and factoring.
final _uses = Expando<_AssetUses>();
_AssetUses _assetsOf(Node n) => _uses[n.readProperties] ??= _AssetUses();

class _AssetUses {
  final icons = <String>{}, pictures = <String>{};
  final dynamicIcons = <String>{}, dynamicPictures = <String>{};
  final glyphs = <String, bool>{};
}

final _assetOrigins = Expando<_AssetUses>();

Lit _assetLiteral(Node node, String value) {
  final lit = Lit.string(value);
  _assetOrigins[lit] = _assetsOf(node);
  return lit;
}

class _ComponentSources {
  _ComponentSources(this.params);
  final List<ParameterSchema> params;
  final nodes = <Node>[];
}

ParameterSchema _parameter(String name, String type, String role) {
  final r = role.toLowerCase();
  final semantic = switch (type.replaceAll('?', '')) {
    'Color' => 'color',
    'double' || 'int' || 'num' => 'number',
    'IconData' => 'icon',
    'VoidCallback' => 'action',
    final t when t.startsWith('ValueChanged<') || t.startsWith('void Function(') => 'action',
    final t when t.startsWith('({') && (r == 'tone' || t.contains('Color')) => 'color',
    _ when r.contains('svg') || r.contains('glyph') => 'glyph',
    _ when r.contains('picture') || r == 'image' => 'picture',
    _ when r.contains('icon') => 'icon',
    _ when r.startsWith('on') || r == 'href' || r == 'route' => 'action',
    _ => 'text',
  };
  return ParameterSchema(name: name, dartType: type, semanticRole: semantic);
}

bool _hasColor(X? root, [Map<String, RecordX> toneMap = const {}]) {
  final seen = Set<X>.identity();
  bool visit(X x) {
    if (!seen.add(x)) return false;
    if (x is Tok) return x.kind == 'c' || visit(x.value);
    if (x is Lit && toneMap[x.code] != null) return visit(toneMap[x.code]!);
    if (x is Call && (x.name == 'Color' || x.name == paletteColorCall)) return true;
    return Emitter._kids(x).any(visit);
  }

  return root != null && visit(root);
}

// Read typed scalar leaves before the record printer inserts declarations,
// qualification, escaping of identifiers, and const contexts.
Object? _rowValue(X value, Map<String, String> glyphKeys, [Map<String, RecordX> toneMap = const {}]) {
  if (value is Tok) return _rowValue(value.value, glyphKeys, toneMap);
  if (value is RecordX) {
    return {for (final (k, v) in value.fields) k: _rowValue(v, glyphKeys, toneMap)};
  }
  if (value is Call) {
    if (value.name == 'Color') return _rowValue(value.pos.single, glyphKeys, toneMap);
    return {
      'kind': value.name,
      'values': [for (final v in value.pos) _rowValue(v, glyphKeys, toneMap)],
      for (final e in value.named.entries) e.key: _rowValue(e.value, glyphKeys, toneMap),
    };
  }
  if (value is Lit) {
    final code = value.code;
    if (toneMap[code] case final toneRec?) return _rowValue(toneRec, glyphKeys, toneMap);
    if (glyphKeys[code] case final key?) return key;
    if (value.stringValue != null) return value.stringValue;
    return switch (code) {
      'true' => true,
      'false' => false,
      'null' => null,
      _ => int.tryParse(code) ?? double.tryParse(code) ?? code,
    };
  }
  if (value is ListX) return [for (final item in value.items) _rowValue(item, glyphKeys, toneMap)];
  return null;
}

final _svgAttribute = RegExp(r"""([\w:-]+)\s*=\s*["']([^"']*)["']""");
Map<String, String> _svgAttrs(String tag) => {for (final m in _svgAttribute.allMatches(tag)) m[1]!: m[2]!};
final _svgText = RegExp(r'<(?:text|tspan|textPath)\b[^>]*>', caseSensitive: false);
final _fixedPaint = RegExp(
  r"""(?:fill|stroke|stop-color|flood-color)\s*[:=]\s*["']?(?!none\b|currentColor\b|transparent\b|url\()[a-z#]""",
  caseSensitive: false,
);

/// The XML is the actual asset sent to the vector renderer. Use a stable
/// content key across source files and transformations of the Dart modules.
String _glyphKey(String svg) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(svg)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return 'g${h.toRadixString(16).padLeft(8, '0')}';
}

Iterable<Node> _subtree(Node node) sync* {
  yield node;
  for (final child in node.elementKids) {
    yield* _subtree(child);
  }
}

Iterable<EmissionDiagnostic> _diagnostics(Page page) sync* {
  for (final d in checkTargetCapabilities(page, TargetProfile.flutter)) {
    if (d.status == CapabilityStatus.supported) continue;
    yield EmissionDiagnostic(
      nodeId: d.nodeId,
      screenId: page.id,
      category: 'capability',
      property: d.feature,
      fallback: d.status.name,
      severity: d.status == CapabilityStatus.rejected ? 'error' : 'warning',
      message: d.reason,
    );
  }
  for (final (i, n) in page.elements.indexed) {
    // Option layout comes from the popup runtime. The UA's option box
    // styles (flex alignment, minimum touch sizes, gaps) never reach layout.
    if (n.tag == 'option' || n.tag == 'optgroup') continue;
    final warned = <String>{};
    for (final (property, value) in n.unsupportedCss) {
      warned.add(property);
      yield EmissionDiagnostic(
        nodeId: n.id ?? 'node$i',
        screenId: page.id,
        category: 'unsupported_css',
        property: property,
        fallback: 'ignored',
        severity: 'warning',
        message: 'Unsupported CSS value $property: $value',
      );
    }
    for (final (style, ua) in [
      (n.style, n.uaProperties),
      for (final r in n.ranges) (r.style, r.uaProperties ?? n.uaProperties),
      for (final d in n.states.values) (d.style, d.uaProperties ?? n.uaProperties),
      for (final r in n.ranges)
        for (final MapEntry(key: key, value: d) in r.states.entries)
          (d.style, d.uaProperties ?? n.states[key]?.uaProperties ?? r.uaProperties ?? n.uaProperties),
    ]) {
      for (final e in physical(style, direction: n.direction, writingMode: n.writingMode).entries) {
        final k = e.key, v = e.value;
        if (ua.contains(k) ||
            n.readProperties.contains(k) ||
            (n.tag == 'svg' &&
                (k == 'fill' || k.startsWith('stroke') || const {'overflow', 'overflow-x', 'overflow-y'}.contains(k))) ||
            warned.contains(k) ||
            k.startsWith('--') ||
            const {
              '',
              'initial',
              'inherit',
              'unset',
              'none',
              'normal',
              'auto',
              'revert',
              'visible',
              'static',
              'transparent',
              '0px',
              '0s',
              '0%',
              'currentcolor',
              'currentColor',
              'rgba(0, 0, 0, 0)',
            }.contains(v) ||
            const {
              'display',
              'position',
              'direction',
              'writing-mode',
              'box-sizing',
              'cursor',
              'flex-shrink',
              '-webkit-font-smoothing',
              '-moz-osx-font-smoothing',
              'will-change',
              'color-scheme',
              'pointer-events',
              'user-select',
              'unicode-bidi',
              'appearance',
              '-webkit-appearance',
              '-webkit-locale',
              '-webkit-user-modify',
              '-webkit-text-fill-color',
              '-webkit-text-stroke-color',
              '-webkit-tap-highlight-color',
              'font-family',
              'font-size',
              'font-style',
              'font-stretch',
              'font-weight',
              'font-kerning',
              'font-variant',
              'color',
              'white-space',
              'white-space-collapse',
              'line-height',
              'text-align',
              'text-transform',
              'letter-spacing',
              'word-spacing',
              'vertical-align',
              'content',
              'visibility',
              'list-style-type',
              'list-style-position',
              'text-rendering',
              'text-size-adjust',
              'text-wrap-mode',
              'text-wrap-style',
              'overflow-wrap',
              'word-break',
              'text-indent',
              'caption-side',
              'border-collapse',
              'border-spacing',
              'color-interpolation',
              'isolation',
            }.contains(k) ||
            k.startsWith('animation-') ||
            k.startsWith('transition-') ||
            (k.startsWith('background-') &&
                k != 'background-blend-mode' &&
                k != 'background-image' &&
                k != 'background-color' &&
                (n.style['background-image'] ?? 'none') == 'none') ||
            (k.startsWith('border-') && (v == 'medium' || v == '0' || v == '100%')) ||
            (k == 'view-transition-name' && v == 'root') ||
            (k == 'overflow-clip-margin' && v == 'content-box') ||
            (k == '-webkit-rtl-ordering' && v == 'logical') ||
            (k == 'text-autospace' && v == 'no-autospace') ||
            (k == 'border-image-width' && v == '1') ||
            (k == 'border-image-repeat' && v == 'stretch') ||
            (k == 'opacity' && v == '1') ||
            (k == 'flex-grow' && v == '0') ||
            (k == '-webkit-text-stroke' && v.startsWith('0px '))) {
          continue;
        }
        warned.add(k);
        yield EmissionDiagnostic(
          nodeId: n.id ?? 'node$i',
          screenId: page.id,
          category: 'unsupported_css',
          property: k,
          fallback: 'ignored',
          severity: 'warning',
          message: 'Unused CSS declaration $k: $v',
        );
      }
    }
  }
}

EmittedManifest collectManifest(
  List<Emitter> emitters,
  SrcPaths paths,
  Tokens tokens,
  SharedStyleSheet? shared,
  SharedComponents? components,
  ScreenVars? appVars, {
  required bool tokenUsesCssBox,
  required bool usesResponsiveHelpers,
  required Set<String> modules,
  required Map<String, Set<String>> helpers,
}) {
  final icons = <IconUsage>[], pictures = <PictureUsage>[], glyphs = <GlyphEntry>[];
  final fonts = <FontUsage>[],
      screens = <ScreenMetadata>[],
      tablesOf = <Emitter, List<RepeatTableSchema>>{},
      diagnostics = <EmissionDiagnostic>[];
  final declarations = <(String, String), Declaration>{};
  final schemas = <ComponentSchema>[];
  final componentUses = <String, Map<String, _ComponentSources>>{};
  final fontKeys = <String>{};
  final keyCache = <String, String>{};
  String glyphKey(String svg) => keyCache.putIfAbsent(svg, () => _glyphKey(svg));
  void declare(
    String module,
    String name,
    String kind, {
    bool constant = false,
    bool color = false,
    bool context = false,
  }) {
    declarations[(module, name)] = Declaration(
      module: module,
      name: name,
      kind: kind,
      isConst: constant,
      hasColor: color,
      usesContext: context,
    );
  }

  void style(String module, String name, (String, X)? entry, bool constant) {
    final kind = entry?.$1;
    declare(
      module,
      name,
      kind == 'decoration'
          ? 'decoration'
          : kind == 'color'
          ? 'color'
          : 'style',
      constant: constant,
      context: !constant,
      color: kind == 'color' || _hasColor(entry?.$2),
    );
  }

  void vars(ScreenVars? sv, String module) {
    if (sv == null) return;
    if (sv.usedConst.isNotEmpty) {
      if (sv.emitInStyles && sv.flatConstInStyles) {
        for (final k in sv.usedConst) {
          final isColor = sv.constColors.containsKey(k);
          declare(module, sv.flatConstNameOf(k), isColor ? 'color' : 'style', constant: true, color: isColor);
        }
      } else {
        declare(module, sv.tokensClass, 'helper', color: sv.usedConst.any(sv.constColors.containsKey));
      }
    }
    if (sv.usedThemed.isNotEmpty) {
      declare(module, sv.colorsClass, 'color', color: true, context: true);
    }
  }

  for (final entry in helpers.entries) {
    for (final name in entry.value) {
      declare(
        entry.key,
        name,
        'helper',
        constant: name == 'pictureFiles',
        context: name != 'pictures' && name != 'pictureFiles',
      );
    }
  }
  if (components != null) {
    for (final svg in components.privateSvgNames) {
      declare(paths.components, svg, 'helper', constant: true);
    }
    for (final name in [
      if (components.shareInteract) 'Interact',
      if (components.shareFocusState) 'FocusState',
      if (components.shareFocusWithin) 'FocusWithin',
      if (components.shareKeyframeDriver) 'KeyframeDriver',
      if (components.shareLocalHover) (components.useCssBoxRuntime ? 'NotifierHoverRegion' : 'HoverRegion'),
      if (components.shareUnfocus) 'unfocus',
    ]) {
      declare(paths.components, name, 'helper', context: name != 'unfocus');
    }
  }
  for (final (name, value, k) in tokens.declarationValues) {
    declare(
      paths.tokens,
      name,
      value is Call && value.name == 'Color' ? 'color' : 'style',
      constant: k,
      context: !k,
      color: _hasColor(value),
    );
  }
  vars(appVars, paths.tokens);
  if (shared != null) {
    for (final e in shared._promotedConsts.entries) {
      style(paths.sharedStyles, e.value, shared.manifestStyles[e.key], true);
    }
    for (final e in shared._promotedFns.entries) {
      style(paths.sharedStyles, e.value, shared.manifestStyles[e.key], false);
    }
    for (final name in [...shared._promotedSvgs.values, ...shared._promotedFeaturePresets.values]) {
      declare(paths.sharedStyles, name, 'helper', constant: true);
    }
  }
  for (final e in emitters) {
    final page = e.page, sid = page.id, module = e.relativePath;
    final sheet = e._emittedStyles;
    final styleModule = sheet == null ? module : e.stylesRelativePath;
    vars(e.screenVars, styleModule);
    if (sheet != null) {
      for (final name in sheet._featurePresetNames.values) {
        if (sheet._isLiveDecl(name)) declare(styleModule, name, 'helper', constant: true);
      }
      for (final name in sheet._constByCode.values) {
        if (sheet._isLiveDecl(name)) {
          style(styleModule, name, sheet.manifestStyles[name], !sheet._finalizedConstNames.contains(name));
        }
      }
      for (final name in sheet._fnByKey.values) {
        if (sheet._isLiveDecl(name)) style(styleModule, name, sheet.manifestStyles[name], false);
      }
      for (final key in sheet._usedSvgs) {
        if (sheet._svgAliases[key] case final name?
            when !sheet._sharedSvgLocalKeys.contains(key) && sheet._isLiveDecl(name)) {
          declare(styleModule, name, 'helper', constant: true);
        }
      }
    } else {
      for (final name in e._svgs.values) {
        declare(module, name, 'helper', constant: true);
      }
    }
    final toneMap = {for (final (nm, rec) in e._toneDecls) nm: rec};
    declare(module, e.screenClass, 'component', context: true, color: _hasColor(e._tree, toneMap));
    final promoted = components?.promotedFor(sid) ?? const <String, PromotedComponentRef>{};
    for (final helper in e._screenHelpers) {
      declare(
        e._declarationModules[helper]!,
        helper,
        'helper',
        constant: helper == '_wordJoiner',
        context: helper != '_wordJoiner' && helper != '_unfocus',
      );
    }
    final bindings = {...e._crossSources};
    for (final d in e._defs) {
      final public = promoted[d.name]?.pubName;
      if (public == null) {
        final file = e._declarationModules[d.name];
        if (file == null) continue;
        declare(file, d.name, 'helper', context: true, color: _hasColor(d.body, toneMap));
      } else {
        final src = bindings.putIfAbsent(
          public,
          () => _ComponentSources([
            for (final (key, type) in d.params) _parameter(key, type, d.roles[key] ?? key),
            for (final (key, type) in components!.liftedFields[public] ?? const <(String, String)>[])
              _parameter(key, type, key),
          ]),
        );
        src.nodes.addAll(d.sources);
      }
    }
    for (final a in e._animWidgetDefs) {
      final public = promoted[a.cls]?.pubName;
      if (public != null) {
        bindings.putIfAbsent(public, () => _ComponentSources([])).nodes.addAll(a.sources);
      } else {
        final file = e._declarationModules[a.cls];
        if (file == null) continue;
        declare(file, a.cls, 'helper', context: true, color: _hasColor(a.builderBody));
      }
    }
    for (final b in bindings.entries) {
      (componentUses[b.key] ??= {})[sid] = b.value;
    }
    final svgKeys = {for (final svg in e._svgs.entries) svg.value: glyphKey(svg.key)};
    for (final (nm, rec) in e._toneDecls) {
      final toneModule = e._declarationModules[nm];
      if (toneModule == null) continue;
      declare(toneModule, nm, 'helper', constant: true, color: _hasColor(rec, toneMap));
    }
    for (final data in e._dataDecls) {
      final dataModule = e._declarationModules[data.name];
      if (dataModule == null) continue;
      final fields = data.params;
      final rows = <Map<String, Object?>>[];
      for (final row in data.items) {
        rows.add(
          row is RecordX
              ? {for (final (key, val) in row.fields) key: _rowValue(val, svgKeys, toneMap)}
              : {fields.first.$1: _rowValue(row, svgKeys, toneMap)},
        );
      }
      final names = rows.first.keys.toSet();
      final params = [
        for (final (key, type, role) in fields)
          if (names.contains(key)) _parameter(key, type, role),
      ];
      (tablesOf[e] ??= []).add(
        RepeatTableSchema(
          name: data.name,
          screenId: sid,
          params: params,
          rows: rows,
          controlTags: {for (final node in data.sources) ...node.controlTags},
        ),
      );
      declare(dataModule, data.name, 'record_table', constant: true, color: data.items.any((x) => _hasColor(x, toneMap)));
    }
    final seenIcons = <String>{}, seenPictures = <String>{}, seenGlyphs = <String>{};
    void font(Map<String, String> props) {
      final family = props['font-family']?.split(',').first.replaceAll('"', '').replaceAll("'", "").trim();
      if (family == null || family.isEmpty) return;
      final weight = switch (props['font-weight']) {
        'bold' => '700',
        'normal' || null => '400',
        final w => w,
      };
      final style = props['font-style'] ?? 'normal', stretch = props['font-stretch'] ?? 'normal';
      final numeric = double.tryParse(weight) ?? 400;
      final faces = page.fonts.where((f) => f.family.toLowerCase() == family.toLowerCase() || f.loadFamily == family);
      final face =
          faces
              .where(
                (f) => f.style == style && f.stretch == stretch && f.minWeight <= numeric && numeric <= f.maxWeight,
              )
              .firstOrNull ??
          faces.where((f) => f.style == style).firstOrNull ??
          faces.firstOrNull;
      final key = '$family|$weight|$style|$stretch|${face?.fileIdentity}';
      if (!fontKeys.add(key)) return;
      fonts.add(
        FontUsage(
          family: family,
          weight: weight,
          style: style,
          stretch: stretch,
          sourcePath: face?.file,
          contentHash:
              face?.contentHash ??
              (face == null || face.fileIdentity == face.file ? null : face.fileIdentity.split(':').last),
        ),
      );
    }

    for (final (i, n) in page.elements.indexed) {
      final id = n.id ?? 'node$i';
      final usage = _assetsOf(n);
      final variants = [...n.states.values, for (final b in n.ranges) ...b.states.values];
      final sourceIcons = <String>{}, sourcePics = <String>{};
      void inputs(Map<String, String?>? attrs, Map<String, String> style) {
        if (n.tag == 'icon' && attrs?['name'] != null) sourceIcons.add(attrs!['name']!);
        for (final raw in [attrs?['src'], attrs?['poster'], style['background-image'], style['mask-image']].nonNulls) {
          for (final match in RegExp(r"""picture:([^'"\s)]+)""").allMatches(raw)) {
            sourcePics.add(match[1]!);
          }
        }
      }

      inputs({...n.attrs, ...n.hookAttrs}, n.style);
      for (final b in n.ranges) {
        inputs(b.attrs, b.style);
      }
      for (final d in variants) {
        inputs(d.attrs, d.style);
      }
      for (final phase in ['preFactor', 'postFactor']) {
        final post = phase == 'postFactor';
        for (final name in post ? usage.icons : sourceIcons) {
          seenIcons.add(name);
          icons.add(
            IconUsage(
              name: name,
              screenId: sid,
              nodeId: id,
              phase: phase,
              dynamic: sourceIcons.length > 1 || (post && usage.dynamicIcons.contains(name)),
            ),
          );
        }
        for (final pic in post ? usage.pictures : sourcePics) {
          final resource = page.pictureResources[pic];
          final path = resource?.sourcePath ?? e._pictureFile(pic);
          final kind = resource?.kind == 'svg' || path?.endsWith('.svg') == true || pic.endsWith('.svg')
              ? 'svg'
              : resource?.kind == 'map' || pic.startsWith('map-')
              ? 'map'
              : 'photo';
          seenPictures.add(pic);
          pictures.add(
            PictureUsage(
              id: pic,
              kind: kind,
              screenId: sid,
              nodeId: id,
              phase: phase,
              dynamic: sourcePics.length > 1 || (post && usage.dynamicPictures.contains(pic)),
            ),
          );
        }
      }
      if (n.kids.any((k) => k is Run) || n.text != null || n.control != null) {
        final inherited = {...n.style, ...?n.text};
        font(inherited);
        for (final band in n.ranges) {
          font({...inherited, ...band.style, ...?band.text});
        }
        for (final d in variants) {
          font({...inherited, ...d.style, ...?d.text});
        }
      }
      for (final svg in [n.svg, for (final b in n.ranges) b.svg, for (final d in variants) d.svg].nonNulls) {
        for (final m in _svgText.allMatches(svg)) {
          font(_svgAttrs(m[0]!));
        }
      }
      final dark = usage.glyphs.entries.where((g) => g.value).firstOrNull?.key;
      for (final entry in usage.glyphs.entries) {
        final svg = entry.key, key = glyphKey(svg);
        if (!seenGlyphs.add(key)) continue;
        final attrs = _svgAttrs(svg.split('>').first);
        double? size(String axis) => px(n.style[axis] ?? attrs[axis]) ?? double.tryParse(attrs[axis] ?? '');
        glyphs.add(
          GlyphEntry(
            key: key,
            svg: svg,
            screenId: sid,
            usesCurrentColor: svg.toLowerCase().contains('currentcolor'),
            hasFixedColors: _fixedPaint.hasMatch(svg),
            darkKey: entry.value || dark == null ? null : glyphKey(dark),
            width: size('width'),
            height: size('height'),
          ),
        );
      }
    }
    diagnostics.addAll(_diagnostics(page));
    for (final (node, gap) in e.stats._locations) {
      diagnostics.add(
        EmissionDiagnostic(
          nodeId: node ?? page.root.id ?? 'root',
          screenId: sid,
          category: 'emitter_gap',
          property: '',
          fallback: 'approximation',
          severity: 'warning',
          message: gap,
        ),
      );
    }
    screens.add(
      ScreenMetadata(
        id: sid,
        hasDarkScheme: e.hasDarkScheme,
        declaredIcons: seenIcons,
        declaredPictures: seenPictures,
        declaredGlyphs: seenGlyphs,
        componentDeps: bindings.keys,
      ),
    );
  }
  for (final entry in componentUses.entries) {
    final roots = entry.value.values.expand((v) => v.nodes);
    final uses = roots.expand(_subtree).map(_assetsOf).toList();
    final params = entry.value.values.first.params;
    schemas.add(
      ComponentSchema(
        name: entry.key,
        params: params,
        screenIds: entry.value.keys,
        controlTags: {for (final root in roots) ...root.controlTags},
        iconNames: {for (final u in uses) ...u.icons},
        pictureIds: {for (final u in uses) ...u.pictures},
        glyphKeys: {
          for (final u in uses)
            for (final svg in u.glyphs.keys) glyphKey(svg),
        },
      ),
    );
    declare(
      paths.components,
      entry.key,
      'component',
      context: true,
      color:
          params.any((p) => p.semanticRole == 'color') ||
          roots.expand(_subtree).any((n) => n.style.keys.any((k) => k.endsWith('color'))),
    );
  }
  final forms = emitters.any((e) => e._hasControls || e.usesFormControls);
  final requests = modules.contains(paths.htmlRequest) || emitters.any((e) => e.usesRequests);
  final states = modules.contains(paths.cssStates) || emitters.any((e) => e._statesNeeded);
  final nav = modules.contains(paths.navigation) || emitters.any((e) => e.usesNavigation);
  final placeholders = modules.contains(paths.placeholders);
  return EmittedManifest(
    icons: icons,
    pictures: pictures,
    glyphs: glyphs,
    fonts: fonts,
    declarations: declarations.values,
    components: schemas,
    repeatTables: tablesOf.values.expand((t) => t),
    screens: screens,
    contracts: [
      for (final e in emitters)
        e._contract(tablesOf[e] ?? const [], {
          for (final MapEntry(:key, :value) in (components?.promotedFor(e.page.id) ?? const <String, PromotedComponentRef>{}).entries)
            key: value.pubName,
        }),
    ],
    diagnostics: diagnostics,
    runtimeCapabilities: RuntimeCapabilities(
      usesCssBox: tokenUsesCssBox || components?.importsCssBox == true || emitters.any((e) => e._importsCssBox),
      // Host adapters can replace bundled helpers with css_box/runtime.dart.
      usesCssBoxRuntime:
          usesResponsiveHelpers ||
          nav ||
          forms ||
          requests ||
          emitters.any(
            (e) =>
                e._importsCssBoxRuntime ||
                e.usesInteractHelper ||
                e.usesKeyframeDriverHelper ||
                e.usesFocusStateHelper ||
                e.usesFocusWithinHelper ||
                e.usesUnfocusHelper,
          ),
      usesFormControls: forms,
      usesHtmlRequest: requests,
      usesNavigation: nav,
      usesPlaceholders: placeholders,
      usesStates: states,
      usesMaterial: forms || requests || components?.importsMaterial == true || emitters.any((e) => e._importsMaterial),
    ),
  );
}
