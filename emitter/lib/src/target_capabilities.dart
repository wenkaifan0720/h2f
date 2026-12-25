/// Rendering policy for a portable document. A decision describes one
/// feature, not the availability of a native code generator.
library;

import 'page.dart';

export 'layout/policy.dart';

enum TargetProfile { flutter, swiftui, widgetkit, compose, glance }

enum CapabilityStatus { supported, fallback, rejected }

final class CapabilityDecision {
  const CapabilityDecision(this.nodeId, this.feature, this.status, this.reason);
  final String nodeId, feature, reason;
  final CapabilityStatus status;
  Map<String, Object> toJson() => {'nodeId': nodeId, 'feature': feature, 'status': status.name, 'reason': reason};
}

List<CapabilityDecision> checkTargetCapabilities(Page page, TargetProfile profile) {
  final widget = profile == TargetProfile.widgetkit || profile == TargetProfile.glance;
  final flutter = profile == TargetProfile.flutter;
  final decisions = <CapabilityDecision>[];
  for (final (i, n) in page.elements.indexed) {
    final id = n.id ?? 'node$i';
    void decide(
      String feature, [
      CapabilityStatus status = CapabilityStatus.supported,
      String reason = 'Supported by the target profile',
    ]) {
      decisions.add(CapabilityDecision(id, feature, status, reason));
    }

    if (const {'iframe', 'canvas', 'object', 'embed', 'video', 'audio'}.contains(n.tag)) {
      decide(
        n.tag,
        CapabilityStatus.rejected,
        'No embedded media renderer. Only layout or fallback content can be retained.',
      );
    } else {
      decide(n.tag);
    }
    if (n.hostSlot != null || n.hostRepeat != null) {
      decide('host_binding', CapabilityStatus.fallback, 'Provide the named builder and action bindings in the host.');
    } else if (n.slotExpr != null || n.slotLoop != null) {
      if (flutter) {
        decide('legacy_slot');
      } else {
        decide('legacy_slot', CapabilityStatus.rejected, 'Legacy slots contain Flutter expressions.');
      }
    }
    if (n.isControl) {
      final input = const {'input', 'textarea', 'select'}.contains(n.tag);
      if (widget && input) {
        decide('input', CapabilityStatus.rejected, 'Editable controls require an app view.');
      } else if (widget) {
        decide('action', CapabilityStatus.fallback, 'Use a widget action or app link.');
      } else {
        decide(input ? 'input' : 'action');
      }
    }
    if (n.tag == 'select' && (n.attrs.containsKey('multiple') || n.control?['multiple'] == true)) {
      decide('multiple', CapabilityStatus.fallback, 'The select shows a single selection.');
    }
    final diffs = [...n.states.values, for (final r in n.ranges) ...r.states.values];
    final styles = [n.style, for (final r in n.ranges) r.style, for (final d in diffs) d.style];
    bool has(String key, bool Function(String) matches) => styles.any((s) => s[key] != null && matches(s[key]!));
    if (n.svg != null || n.ranges.any((r) => r.svg != null) || diffs.any((d) => d.svg != null)) {
      if (flutter) {
        decide('svg');
      } else {
        decide('svg', CapabilityStatus.fallback, 'Convert to native vector geometry or rasterize each variant.');
      }
    }
    void effect(String name, String fallback) {
      if (widget) {
        decide(name, CapabilityStatus.fallback, fallback);
      } else {
        decide(name);
      }
    }

    if (['overflow', 'overflow-x', 'overflow-y'].any((k) => has(k, const {'scroll', 'auto'}.contains))) {
      effect('scroll', 'Bound the content to the widget viewport.');
    }
    if (['filter', 'backdrop-filter'].any((k) => has(k, (v) => v.contains('blur(')))) {
      effect('blur', 'Precompose the blurred layer.');
    }
    if (has('animation-name', (v) => v != 'none') || has('transition-duration', (v) => v != '0s' && v != '0ms')) {
      effect('motion', 'Use a static frame or a timeline update.');
    }
    if (has('writing-mode', (v) => v.startsWith('vertical') || v.startsWith('sideways'))) {
      decide('writing-mode', CapabilityStatus.fallback, 'Resolve logical edges while keeping horizontal text layout.');
    }
    if (n.ranges.isNotEmpty) decide('width');
    for (final key in {...n.states.keys, for (final r in n.ranges) ...r.states.keys}) {
      if (key == 'scheme:dark') {
        decide(key);
      } else if (key.startsWith('scheme:') && !key.startsWith('scheme:dark ')) {
        decide(key, CapabilityStatus.rejected, 'Unknown color scheme condition.');
      } else if (widget) {
        decide(key, CapabilityStatus.fallback, 'Render the resting state between widget updates.');
      } else {
        decide(key);
      }
    }
  }
  return List.unmodifiable(decisions);
}
