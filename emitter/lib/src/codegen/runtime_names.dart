/// Symbol tables and import detectors for `package:css_box/runtime.dart` and
/// `package:css_box/states.dart` (css_box ^0.2.3).
library;

import '../defaults.dart' show stripDartStringsAndComments;
import '../runtime.dart' show readsCssStates;

/// Public symbols exported by `package:css_box/runtime.dart` (css_box 0.2.3).
const cssBoxRuntimeNames = <String>{
  // form_controls.dart
  'FormOverlay',
  'HtmlCheckbox',
  'HtmlDateField',
  'HtmlDatePickerIcon',
  'HtmlRadio',
  'HtmlRangeInput',
  'HtmlSelect',
  'HtmlSelectOption',
  'HtmlSelectValue',
  'HtmlTextInput',
  // html_request.dart
  'HtmlAnchorTarget',
  'HtmlFormField',
  'HtmlFormScope',
  'HtmlLink',
  'HtmlRequest',
  'HtmlRequestHandler',
  'HtmlRequestKind',
  'HtmlRequestScope',
  // interact.dart
  'AnimatedDecoratedBox',
  'AnimatedRotate',
  'AnimatedTranslate',
  'FocusState',
  'FocusWithin',
  'HoverRegion',
  'Interact',
  'KeyframeDriver',
  'TapAction',
  'unfocus',
  // navigation.dart
  'RouteHandler',
  'RouteScope',
  // responsive.dart
  'DarkScheme',
  'ResponsiveContext',
  'ResponsiveWidth',
};

/// Direct type/class/typedef symbols from `package:css_box/runtime.dart`
/// (excluding lowercase `unfocus` and extension names matched via call/member syntax).
const _cssBoxRuntimeTypeNames = <String>{
  'FormOverlay',
  'HtmlCheckbox',
  'HtmlDateField',
  'HtmlDatePickerIcon',
  'HtmlRadio',
  'HtmlRangeInput',
  'HtmlSelect',
  'HtmlSelectOption',
  'HtmlSelectValue',
  'HtmlTextInput',
  'HtmlAnchorTarget',
  'HtmlFormField',
  'HtmlFormScope',
  'HtmlLink',
  'HtmlRequest',
  'HtmlRequestHandler',
  'HtmlRequestKind',
  'HtmlRequestScope',
  'AnimatedDecoratedBox',
  'AnimatedRotate',
  'AnimatedTranslate',
  'FocusState',
  'FocusWithin',
  'HoverRegion',
  'Interact',
  'KeyframeDriver',
  'TapAction',
  'RouteHandler',
  'RouteScope',
  'DarkScheme',
  'ResponsiveContext',
  'ResponsiveWidth',
};

/// Public symbols exported by `package:css_box/states.dart` (css_box 0.2.3).
const cssBoxStatesNames = <String>{
  'CssAnimation',
  'CssState',
  'CssStateReads',
  'CssStates',
  'CssStatesState',
  'StateOwner',
  'StateToggle',
  'Steps',
  'Timing',
  'cssKey',
  'focusVisible',
  'focusWithin',
};

final _identRx = RegExp(r'(?<!\.)\b[A-Za-z_]\w*\b');
final _unfocusCallRx = RegExp(r'(?<![.\w])unfocus\s*\(');
final _responsiveMemberRx = RegExp(r'\bcontext\.(?:isDark|w|h)\b|\.bp(?:<[^>]+>)?\(');

/// Whether Dart [source] references any widget, typedef, helper function, or
/// extension method exported by `package:css_box/runtime.dart`.
bool usesCssBoxRuntime(String source, {bool stripped = false}) {
  final code = stripped ? source : stripDartStringsAndComments(source);
  if (_responsiveMemberRx.hasMatch(code) || _unfocusCallRx.hasMatch(code)) {
    return true;
  }
  for (final m in _identRx.allMatches(code)) {
    if (_cssBoxRuntimeTypeNames.contains(m[0]!)) return true;
  }
  return false;
}

/// Whether Dart [source] references any widget, type, constant, or extension
/// method exported by `package:css_box/states.dart`.
bool usesCssBoxStates(String source, {bool library = false}) => readsCssStates(source, library: library);

/// Minimal stub declarations for `verifyLibraries` in `ir_verify.dart` so I2/I4
/// checks validate imports and constness of `package:css_box/runtime.dart`.
const cssBoxRuntimeVerifyStub = '''
enum HtmlRequestKind { link, form, download }
typedef HtmlRequestHandler = void Function(HtmlRequest request);
typedef RouteHandler = void Function(String route);
class HtmlRequest {
  const HtmlRequest();
  const HtmlRequest.link();
  const HtmlRequest.form();
}
class HtmlRequestScope { const HtmlRequestScope(); }
class HtmlAnchorTarget { const HtmlAnchorTarget(); }
class HtmlFormScope { const HtmlFormScope(); }
class HtmlFormField { const HtmlFormField(); }
class HtmlLink { const HtmlLink(); }
class FormOverlay { const FormOverlay(); }
class HtmlTextInput { const HtmlTextInput(); }
class HtmlRangeInput { const HtmlRangeInput(); }
class HtmlSelect { const HtmlSelect(); }
class HtmlSelectOption { const HtmlSelectOption(); }
class HtmlSelectValue { const HtmlSelectValue(); }
class HtmlCheckbox { const HtmlCheckbox(); }
class HtmlRadio { const HtmlRadio(); }
class HtmlDateField { const HtmlDateField(); }
class HtmlDatePickerIcon { const HtmlDatePickerIcon(); }
class Interact { const Interact(); }
class HoverRegion { const HoverRegion(); }
class TapAction { const TapAction(); }
class AnimatedDecoratedBox { const AnimatedDecoratedBox(); }
class AnimatedTranslate { const AnimatedTranslate(); }
class AnimatedRotate { const AnimatedRotate(); }
class FocusWithin { const FocusWithin(); }
class FocusState { const FocusState(); }
class KeyframeDriver { const KeyframeDriver(); }
class RouteScope { const RouteScope(); }
void unfocus() {}
extension DarkScheme on Object {}
extension ResponsiveContext on Object {}
extension ResponsiveWidth on double {}
''';

/// Minimal stub declarations for `verifyLibraries` in `ir_verify.dart` so I2/I4
/// checks validate imports and constness of `package:css_box/states.dart`.
const cssBoxStatesVerifyStub = '''
class Timing {
  const Timing();
  const Timing.widths();
  static const none = Timing();
}
class Steps { const Steps(); }
class CssAnimation { const CssAnimation(); }
class CssState { const CssState(); }
const focusVisible = CssState();
const focusWithin = CssState();
String cssKey(Object state) => '';
class CssStates { const CssStates(); }
class CssStatesState {}
class StateOwner { const StateOwner(); }
class StateToggle { const StateToggle(); }
extension CssStateReads on Object {}
''';
