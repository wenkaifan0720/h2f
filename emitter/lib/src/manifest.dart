/// Immutable snapshots of the source uses and declarations of one emission.
library;

import 'manifest_contract.dart';

export 'manifest_contract.dart';

Object? _freeze(Object? v) => switch (v) {
  Map m => Map<String, Object?>.unmodifiable({for (final e in m.entries) e.key as String: _freeze(e.value)}),
  List l => List<Object?>.unmodifiable(l.map(_freeze)),
  _ => v,
};

final class IconUsage {
  const IconUsage({
    required this.name,
    required this.screenId,
    required this.nodeId,
    required this.phase,
    required this.dynamic,
  });
  final String name;
  final String screenId;
  final String nodeId;
  final String phase;
  final bool dynamic;
  Map<String, Object?> toJson() => {
    'name': name,
    'screenId': screenId,
    'nodeId': nodeId,
    'phase': phase,
    'dynamic': dynamic,
  };
}

final class PictureUsage {
  const PictureUsage({
    required this.id,
    required this.kind,
    required this.screenId,
    required this.nodeId,
    required this.phase,
    required this.dynamic,
  });
  final String id;
  final String kind;
  final String screenId;
  final String nodeId;
  final String phase;
  final bool dynamic;
  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'screenId': screenId,
    'nodeId': nodeId,
    'phase': phase,
    'dynamic': dynamic,
  };
}

final class GlyphEntry {
  const GlyphEntry({
    required this.key,
    required this.svg,
    required this.screenId,
    required this.usesCurrentColor,
    required this.hasFixedColors,
    this.darkKey,
    this.width,
    this.height,
  });
  final String key;
  final String svg;
  final String screenId;
  final bool usesCurrentColor;
  final bool hasFixedColors;
  final String? darkKey;
  final double? width;
  final double? height;
  Map<String, Object?> toJson() => {
    'key': key,
    'svg': svg,
    'screenId': screenId,
    'usesCurrentColor': usesCurrentColor,
    'hasFixedColors': hasFixedColors,
    'darkKey': darkKey,
    'width': width,
    'height': height,
  };
}

final class FontUsage {
  const FontUsage({
    required this.family,
    required this.weight,
    required this.style,
    required this.stretch,
    this.contentHash,
    this.sourcePath,
  });
  final String family;
  final String weight;
  final String style;
  final String stretch;
  final String? contentHash;
  final String? sourcePath;
  Map<String, Object?> toJson() => {
    'family': family,
    'weight': weight,
    'style': style,
    'stretch': stretch,
    'contentHash': contentHash,
    'sourcePath': sourcePath,
  };
}

final class Declaration {
  const Declaration({
    required this.name,
    required this.module,
    required this.kind,
    required this.isConst,
    required this.hasColor,
    required this.usesContext,
  });
  final String name;
  final String module;
  final String kind;
  final bool isConst;
  final bool hasColor;
  final bool usesContext;
  Map<String, Object?> toJson() => {
    'name': name,
    'module': module,
    'kind': kind,
    'isConst': isConst,
    'hasColor': hasColor,
    'usesContext': usesContext,
  };
}

final class ParameterSchema {
  const ParameterSchema({required this.name, required this.dartType, required this.semanticRole});
  final String name;
  final String dartType;
  final String semanticRole;
  Map<String, Object?> toJson() => {'name': name, 'dartType': dartType, 'semanticRole': semanticRole};
}

final class ComponentSchema {
  ComponentSchema({
    required this.name,
    required Iterable<ParameterSchema> params,
    required Iterable<String> screenIds,
    required Iterable<String> controlTags,
    required Iterable<String> glyphKeys,
    required Iterable<String> iconNames,
    required Iterable<String> pictureIds,
  }) : params = List.unmodifiable(params),
       screenIds = List.unmodifiable(screenIds),
       controlTags = List.unmodifiable(controlTags),
       glyphKeys = List.unmodifiable(glyphKeys),
       iconNames = List.unmodifiable(iconNames),
       pictureIds = List.unmodifiable(pictureIds);
  final String name;
  final List<ParameterSchema> params;
  final List<String> screenIds;
  final List<String> controlTags;
  final List<String> glyphKeys;
  final List<String> iconNames;
  final List<String> pictureIds;
  bool get hasInteractiveControls => controlTags.isNotEmpty;
  Map<String, Object?> toJson() => {
    'hasInteractiveControls': hasInteractiveControls,
    'name': name,
    'params': [for (final entry in params) entry.toJson()],
    'screenIds': screenIds,
    'controlTags': controlTags,
    'glyphKeys': glyphKeys,
    'iconNames': iconNames,
    'pictureIds': pictureIds,
  };
}

final class RepeatTableSchema {
  RepeatTableSchema({
    required this.name,
    required this.screenId,
    required Iterable<ParameterSchema> params,
    required Iterable<String> controlTags,
    required Iterable<Map<String, Object?>> rows,
  }) : params = List.unmodifiable(params),
       controlTags = List.unmodifiable(controlTags),
       rows = List.unmodifiable(rows.map((r) => _freeze(r) as Map<String, Object?>));
  final String name;
  final String screenId;
  final List<ParameterSchema> params;
  final List<String> controlTags;
  final List<Map<String, Object?>> rows;
  bool get hasInteractiveControls => controlTags.isNotEmpty;
  Map<String, Object?> toJson() => {
    'hasInteractiveControls': hasInteractiveControls,
    'name': name,
    'screenId': screenId,
    'params': [for (final entry in params) entry.toJson()],
    'controlTags': controlTags,
    'rows': rows,
  };
}

final class RuntimeCapabilities {
  const RuntimeCapabilities({
    this.usesCssBox = false,
    this.usesCssBoxRuntime = false,
    this.usesFormControls = false,
    this.usesHtmlRequest = false,
    this.usesNavigation = false,
    this.usesPlaceholders = false,
    this.usesStates = false,
    this.usesMaterial = false,
  });
  final bool usesCssBox;
  final bool usesCssBoxRuntime;
  final bool usesFormControls;
  final bool usesHtmlRequest;
  final bool usesNavigation;
  final bool usesPlaceholders;
  final bool usesStates;
  final bool usesMaterial;
  Map<String, Object?> toJson() => {
    'usesCssBox': usesCssBox,
    'usesCssBoxRuntime': usesCssBoxRuntime,
    'usesFormControls': usesFormControls,
    'usesHtmlRequest': usesHtmlRequest,
    'usesNavigation': usesNavigation,
    'usesPlaceholders': usesPlaceholders,
    'usesStates': usesStates,
    'usesMaterial': usesMaterial,
  };
}

final class ScreenMetadata {
  ScreenMetadata({
    required this.id,
    required this.hasDarkScheme,
    required Iterable<String> declaredIcons,
    required Iterable<String> declaredPictures,
    required Iterable<String> declaredGlyphs,
    required Iterable<String> componentDeps,
  }) : declaredIcons = List.unmodifiable(declaredIcons),
       declaredPictures = List.unmodifiable(declaredPictures),
       declaredGlyphs = List.unmodifiable(declaredGlyphs),
       componentDeps = List.unmodifiable(componentDeps);
  final String id;
  final bool hasDarkScheme;
  final List<String> declaredIcons;
  final List<String> declaredPictures;
  final List<String> declaredGlyphs;
  final List<String> componentDeps;
  Map<String, Object?> toJson() => {
    'id': id,
    'hasDarkScheme': hasDarkScheme,
    'declaredIcons': declaredIcons,
    'declaredPictures': declaredPictures,
    'declaredGlyphs': declaredGlyphs,
    'componentDeps': componentDeps,
  };
}

final class EmissionDiagnostic {
  const EmissionDiagnostic({
    required this.nodeId,
    required this.screenId,
    required this.category,
    required this.property,
    required this.fallback,
    required this.severity,
    required this.message,
  });
  final String nodeId;
  final String screenId;
  final String category;
  final String property;
  final String fallback;
  final String severity;
  final String message;
  Map<String, Object?> toJson() => {
    'nodeId': nodeId,
    'screenId': screenId,
    'category': category,
    'property': property,
    'fallback': fallback,
    'severity': severity,
    'message': message,
  };
}

final class EmittedManifest {
  EmittedManifest({
    required Iterable<IconUsage> icons,
    required Iterable<PictureUsage> pictures,
    required Iterable<GlyphEntry> glyphs,
    required Iterable<FontUsage> fonts,
    required Iterable<Declaration> declarations,
    required Iterable<ComponentSchema> components,
    required Iterable<RepeatTableSchema> repeatTables,
    required this.runtimeCapabilities,
    required Iterable<ScreenMetadata> screens,
    required Iterable<EmissionDiagnostic> diagnostics,
    Iterable<ScreenContract> contracts = const [],
  }) : contracts = List.unmodifiable(contracts),
       icons = List.unmodifiable(icons),
       pictures = List.unmodifiable(pictures),
       glyphs = List.unmodifiable(glyphs),
       fonts = List.unmodifiable(fonts),
       declarations = List.unmodifiable(declarations),
       components = List.unmodifiable(components),
       repeatTables = List.unmodifiable(repeatTables),
       screens = List.unmodifiable(screens),
       diagnostics = List.unmodifiable(diagnostics);
  final List<IconUsage> icons;
  final List<PictureUsage> pictures;
  final List<GlyphEntry> glyphs;
  final List<FontUsage> fonts;
  final List<Declaration> declarations;
  final List<ComponentSchema> components;
  final List<RepeatTableSchema> repeatTables;
  final RuntimeCapabilities runtimeCapabilities;
  final List<ScreenMetadata> screens;
  final List<EmissionDiagnostic> diagnostics;

  /// What each screen asks of its app. New in version 2.
  final List<ScreenContract> contracts;

  String get formatVersion => 'h2f.manifest/2';

  /// The versions a reader of which can read this one: nothing they had changed.
  List<String> get compatibleWith => const ['h2f.manifest/1'];
  static final empty = EmittedManifest(
    icons: [],
    pictures: [],
    glyphs: [],
    fonts: [],
    declarations: [],
    components: [],
    repeatTables: [],
    runtimeCapabilities: const RuntimeCapabilities(),
    screens: [],
    diagnostics: [],
  );
  Map<String, Object?> toJson() => {
    'formatVersion': formatVersion,
    'compatibleWith': compatibleWith,
    'icons': [for (final entry in icons) entry.toJson()],
    'pictures': [for (final entry in pictures) entry.toJson()],
    'glyphs': [for (final entry in glyphs) entry.toJson()],
    'fonts': [for (final entry in fonts) entry.toJson()],
    'declarations': [for (final entry in declarations) entry.toJson()],
    'components': [for (final entry in components) entry.toJson()],
    'repeatTables': [for (final entry in repeatTables) entry.toJson()],
    'runtimeCapabilities': runtimeCapabilities.toJson(),
    'screens': [for (final entry in screens) entry.toJson()],
    'diagnostics': [for (final entry in diagnostics) entry.toJson()],
    'contracts': [for (final entry in contracts) entry.toJson()],
  };
}
