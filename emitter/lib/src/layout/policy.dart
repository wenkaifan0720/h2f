/// What the layout lowering knows, and what it does where that is not enough:
/// the facts it reasons in ([FitFact], [HeightFacts]) and the one table of
/// choices between what Chrome draws and what a phone's text may grow to
/// ([LayoutPolicyRules]).
library;

import 'dart:async' show runZoned, Zone;
import 'dart:io' show Platform;

/// Whether what a box holds fits the room it has. A width nobody could work
/// out is [unknown], which is no reason to write a `Row` or a `Column` that
/// draws stripes where it is short: only [proven] is.
enum FitFact {
  proven,
  refuted,
  unknown;

  /// Whether [needs] px fit [room] px, null where one is not known.
  static FitFact of(double? needs, double? room) {
    if (needs == null || room == null) return unknown;
    return needs <= room + 0.01 ? proven : refuted;
  }

  /// Both facts at once: refuted where one is, proven only where both are.
  FitFact and(FitFact other) => this == refuted || other == refuted
      ? refuted
      : this == unknown || other == unknown
      ? unknown
      : proven;
}

/// The two things a box's given height says of a column in it, which are not
/// the same: a `FlexLine` measures its cells with no height, so that nothing
/// in one may expand, and then lays them out in the height it has.
final class HeightFacts {
  const HeightFacts({required this.childrenMayExpand, required this.heightIsFixed});

  /// Whether every pass hands the column a height, so that an `Expanded` or a
  /// `Spacer` in it has something to take.
  final bool childrenMayExpand;

  /// Whether the column is laid out in a height its content does not make, so
  /// that content taller than that stands out of it.
  final bool heightIsFixed;
}

/// Which answer a lowering gives where CSS and larger text disagree.
enum LayoutPolicy {
  /// What Chrome draws, to the pixel.
  chromeExact,

  /// What an app wants of the same screen: built-in widgets, and boxes that
  /// grow with their text.
  responsive,
}

/// A stated height round text that larger text outgrows.
enum FixedHeightRule {
  /// The box keeps its height, and what is past it stands out.
  standsOut,

  /// The height is the least the box has.
  grows,
}

/// Items of a line that share its room by the sizes of their content.
enum ShareRule {
  /// `FlexLine`, which shares it as css-flexbox-1 9.7 does.
  byContent,

  /// `Flexible` and `Expanded` with weights.
  byWeight,
}

/// An item of a line that CSS keeps as wide as its longest word.
enum LongestWordRule {
  /// `FlexLine`, which measures the word.
  held,

  /// `Flexible`, which breaks the word where the line is short of it.
  gives,
}

/// A line height that comes to a fraction of a pixel.
enum LineHeightRule {
  /// `LineBox`, which puts the baseline where Chrome does.
  onPixel,

  /// `TextStyle.height`.
  textStyle,
}

/// What built-in widgets do not lay out at all: words broken by rule, mixed
/// inline content, tables of irregular spans, grids of uneven tracks.
enum IrregularRule { cssBox }

/// The choices of a [LayoutPolicy], one for each thing the two answer apart.
final class LayoutPolicyRules {
  const LayoutPolicyRules._({
    required this.policy,
    required this.fixedHeight,
    required this.shares,
    required this.longestWord,
    required this.lineHeight,
  });

  final LayoutPolicy policy;
  final FixedHeightRule fixedHeight;
  final ShareRule shares;
  final LongestWordRule longestWord;
  final LineHeightRule lineHeight;

  /// Chrome places glyphs on pixel baselines and shifts the first cluster.
  /// A scaled Flutter paragraph uses its own line metrics.
  bool get compensateGlyphPosition => lineHeight == LineHeightRule.onPixel;

  /// The same in both.
  IrregularRule get irregular => IrregularRule.cssBox;

  static const chromeExact = LayoutPolicyRules._(
    policy: LayoutPolicy.chromeExact,
    fixedHeight: FixedHeightRule.standsOut,
    shares: ShareRule.byContent,
    longestWord: LongestWordRule.held,
    lineHeight: LineHeightRule.onPixel,
  );

  static const responsive = LayoutPolicyRules._(
    policy: LayoutPolicy.responsive,
    fixedHeight: FixedHeightRule.grows,
    shares: ShareRule.byWeight,
    longestWord: LongestWordRule.gives,
    lineHeight: LineHeightRule.textStyle,
  );

  static LayoutPolicyRules of(LayoutPolicy policy) => switch (policy) {
    LayoutPolicy.chromeExact => chromeExact,
    LayoutPolicy.responsive => responsive,
  };
}

/// Which policy a plain lowering follows when [Options.layoutPolicy] is null:
/// the one [run] sets round it, or the one `H2F_LAYOUT_POLICY` names.
abstract final class LayoutPolicyConfig {
  static const environmentKey = 'H2F_LAYOUT_POLICY';
  static final LayoutPolicy _asked = parse(Platform.environment[environmentKey]);

  static LayoutPolicy get policy => (Zone.current[LayoutPolicyConfig] as LayoutPolicy?) ?? _asked;

  /// The policy [name] names; Chrome's where it is unset.
  static LayoutPolicy parse(String? name) {
    if (name == null || name.isEmpty) return LayoutPolicy.chromeExact;
    return LayoutPolicy.values.asNameMap()[name] ??
        (throw ArgumentError.value(name, environmentKey, 'not one of ${LayoutPolicy.values.asNameMap().keys.join(', ')}'));
  }

  /// [body] with [policy] in force in it, whatever the environment names.
  static T run<T>(LayoutPolicy policy, T Function() body) => runZoned(body, zoneValues: {LayoutPolicyConfig: policy});

  /// The rules of a lowering. The reference one is Chrome's in any policy.
  static LayoutPolicyRules rulesFor({LayoutPolicy? policy, required bool referenceOnly}) =>
      referenceOnly ? LayoutPolicyRules.chromeExact : LayoutPolicyRules.of(policy ?? LayoutPolicyConfig.policy);
}
