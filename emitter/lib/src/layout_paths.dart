/// Output directory layout and relative import URI resolution for emitted packages.
library;

/// Directory layout under `lib/src/` for generated Flutter packages.
enum PackageLayout {
  /// Flat layout (`lib/src/<screen>.dart`, `lib/src/tokens.dart`, ...).
  /// Default for backwards compatibility with existing callers and bundlers.
  flat,

  /// Modular layout grouping theme, shared components, runtime helpers, and
  /// screens under `lib/src/{theme,components,runtime,screens}/`.
  modular,
}

/// Canonical `lib/src/`-relative file paths for a given [PackageLayout].
class SrcPaths {
  const SrcPaths(this.layout);

  final PackageLayout layout;

  bool get isModular => layout == PackageLayout.modular;

  String get tokens => isModular ? 'theme/tokens.dart' : 'tokens.dart';
  String get sharedStyles => isModular ? 'theme/shared_styles.dart' : 'shared_styles.dart';
  String get components => isModular ? 'components/components.dart' : 'components.dart';
  String get componentsDir => 'components';
  String get componentsBarrel => '$componentsDir/components.dart';
  String get componentHelpers => '$componentsDir/helpers.dart';
  String componentFile(String fileName) => '$componentsDir/$fileName';
  String get cssStates => isModular ? 'runtime/css_states.dart' : 'css_states.dart';
  String get formControls => isModular ? 'runtime/form_controls.dart' : 'form_controls.dart';
  String get htmlRequest => isModular ? 'runtime/html_request.dart' : 'html_request.dart';
  String get navigation => isModular ? 'runtime/navigation.dart' : 'navigation.dart';
  String get placeholders => isModular ? 'runtime/placeholders.dart' : 'placeholders.dart';

  String screenEntry(String stem, String fileName, {required bool splitIntoDir}) {
    final base = splitIntoDir ? '$stem/$fileName' : fileName;
    return isModular ? 'screens/$base' : base;
  }

  String screenStyles(String stem, String stylesFileName, {required bool splitIntoDir}) {
    final base = splitIntoDir ? '$stem/$stylesFileName' : stylesFileName;
    return isModular ? 'screens/$base' : base;
  }

  String screenPart(String stem, String partFile) =>
      isModular ? 'screens/$stem/$partFile' : '$stem/$partFile';

  /// POSIX relative import URI from [fromFile] to [toFile], both relative to `lib/src/`.
  static String relativeUri(String fromFile, String toFile) {
    final fromDir = fromFile.split('/')..removeLast();
    final toParts = toFile.split('/');
    var common = 0;
    while (common < fromDir.length &&
        common < toParts.length - 1 &&
        fromDir[common] == toParts[common]) {
      common++;
    }
    return [
      for (var i = common; i < fromDir.length; i++) '..',
      ...toParts.skip(common),
    ].join('/');
  }
}
