/// Typed boundaries between the Flutter emitter and an embedding application.
library;

import 'code.dart';
import 'layout/policy.dart';
import 'page.dart';
import 'state_key.dart';

/// Slots in a host's screen widget. Each argument is a Widget. An empty
/// region is a SizedBox.shrink so the shell keeps its shape across variants.
enum HostRegion { head, body, dock, layer }

/// The host supplies a constructor (or function) with named region arguments.
/// [container] selects the container whose direct children occupy the slots.
/// By default this is the document body. Its outer layout, scrolling, insets
/// and keyboard handling belong to the shell.
final class HostRegions {
  const HostRegions({
    required this.shell,
    required this.regionOf,
    this.container,
    this.sectionName,
    this.minimumWidth = 320,
    this.maxHeights = const {},
  });

  final String shell;
  final HostRegion Function(Node child) regionOf;
  final Node Function(Page page)? container;
  final String Function(HostRegion region)? sectionName;

  /// The smallest usable width after the shell has applied its own insets.
  /// The actual allocation remains a Flutter constraint at build time.
  final double minimumWidth;

  /// Optional finite height constraints for independently scrolling slots.
  /// For example, a pinned header and dock can each use a host function of
  /// the current viewport minus keyboard and safe-area insets. A short child
  /// keeps its natural height. Content exceeding its limit stays reachable.
  /// Omit a slot when the host already provides its scrolling viewport.
  final Map<HostRegion, X> maxHeights;

  HostProjection project(Page page) {
    if (!minimumWidth.isFinite || minimumWidth <= 0) {
      throw ArgumentError.value(minimumWidth, 'minimumWidth');
    }
    final parent =
        container?.call(page) ?? page.root.elementKids.where((n) => n.tag == 'body').firstOrNull ?? page.root;
    if (!page.elements.contains(parent)) throw ArgumentError('Host container is outside the page');
    final roots = {for (final r in HostRegion.values) r: <String>[]};
    final byId = <String, HostRegion>{};
    void include(Node n, HostRegion region) {
      if (n.id case final id?) byId[id] = region;
      for (final c in n.elementKids) {
        include(c, region);
      }
    }

    for (final child in parent.kids) {
      if (child is Run && child.text.trim().isEmpty) continue;
      if (child is! Node || child.id == null) {
        throw ArgumentError('Host region roots must be elements with stable IDs');
      }
      final region = regionOf(child);
      roots[region]!.add(child.id!);
      include(child, region);
    }

    // Each affected slot retains the *whole* key. A media or scheme clause
    // has no element ID. An owner need not be mounted in the reading slot.
    final keys = <String, ParsedStateKey>{};
    final reads = {for (final r in HostRegion.values) r: <String>{}};
    for (final MapEntry(key: key, value: targets) in page.stateIndex.entries) {
      final parsed = keys[key] = ParsedStateKey.parse(key);
      final global = parsed.clauses.any((c) => c is SchemeClause || c is MediaClause);
      for (final id in targets) {
        final slot = byId[id] ?? byId[id.split('::').first];
        if (slot != null) {
          reads[slot]!.add(key);
        } else if (global || id == parent.id || id == page.root.id) {
          for (final set in reads.values) {
            set.add(key);
          }
        }
      }
    }
    return HostProjection._(
      Map.unmodifiable({for (final e in roots.entries) e.key: List<String>.unmodifiable(e.value)}),
      Map.unmodifiable(byId),
      Map.unmodifiable(keys),
      Map.unmodifiable({for (final e in reads.entries) e.key: Set<String>.unmodifiable(e.value)}),
    );
  }
}

/// One projection is shared by every band, pseudo-state and animation frame.
/// Regions remain in one graph for state ownership and parameter lifting.
final class HostProjection {
  HostProjection._(this.roots, this.regionById, this.keys, this.reads);
  final Map<HostRegion, List<String>> roots;
  late final Set<String> rootIds = Set.unmodifiable(roots.values.expand((ids) => ids));
  final Map<String, HostRegion> regionById;
  final Map<String, ParsedStateKey> keys;
  final Map<HostRegion, Set<String>> reads;

  Set<String> ownersOf(HostRegion region) => {for (final key in reads[region]!) ...keys[key]!.names};
}

/// A hook sees the original typed call including size, fit and semantics.
/// Return the call unchanged to use Flutter's implementation for this asset.
typedef HostAssetBuilder = X Function(Call original);

/// Host bindings are trusted compiler inputs. Use qualified names in shell,
/// asset and theme expressions and supply their import prefixes in [imports].
/// No changes to a standalone Flutter conversion are required.
final class HostTarget {
  const HostTarget({
    this.regions,
    this.isDark,
    this.picture,
    this.pictureProvider,
    this.svg,
    this.font,
    this.imports = const {},
    this.splitSections = false,
    this.layoutPolicy,
    this.parameters = const {},
    this.previewArguments = const {},
  });

  static const standalone = HostTarget();
  final HostRegions? regions;
  final LayoutPolicy? layoutPolicy;
  final bool splitSections;

  /// A boolean Dart expression in the lexical scope of BuildContext context.
  final String? isDark;

  /// Host library prefix to package URI.
  final Map<String, String> imports;

  /// Required screen fields (name to Dart type) bound by refs in host slots.
  /// Explicit callbacks and slot actions are lifted separately.
  final Map<String, String> parameters;

  /// Arguments for the generated package gallery and preview router only.
  /// When using emitPages directly the host supplies the arguments at runtime.
  final Map<String, X> previewArguments;

  final HostAssetBuilder? picture, pictureProvider, svg;

  /// Must remain a style constructor, including when used for DefaultTextStyle.
  final Call Function(Call style)? font;

  bool get hasBindings => regions != null || parameters.isNotEmpty || imports.isNotEmpty;

  bool get hasAssets => picture != null || pictureProvider != null || svg != null || font != null;

  X bindAsset(X value) {
    if (value is! Call || value.hostCall) return value;
    final builder = switch (value.name) {
      'pictures' => pictureProvider,
      'Image' || 'Image.memory' || 'Image.asset' => picture,
      'SvgPicture.string' || 'SvgPicture.memory' || 'SvgPicture.asset' => svg,
      'TextStyle' || 'InlineFont' || 'StrutStyle' when value.named.containsKey('fontFamily') => font,
      _ => null,
    };
    return builder?.call(value) ?? value;
  }

  Iterable<String> importsFor(String codeOnly) sync* {
    for (final MapEntry(:key, :value) in imports.entries) {
      if (RegExp('(?<![.\\w])${RegExp.escape(key)}\\.').hasMatch(codeOnly)) {
        yield 'import ${str(value)} as $key;';
      }
    }
  }
}
