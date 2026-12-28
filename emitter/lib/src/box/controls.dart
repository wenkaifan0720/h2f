part of '../emitter.dart';

/// Native form control detection, sizing, and line-level rendering.
extension _Controls on Emitter {
  bool _baselineAtBottom(Node n) {
    if (n.tag == 'textarea' || n.tag == 'progress' || n.tag == 'meter') return true;
    if (n.tag == 'svg' && _display(n) == 'inline') return true;
    if (n.tag == 'input' && const {'checkbox', 'radio', 'range', 'color'}.contains(_controlKind(n))) return true;
    final ox = n['overflow-x'] ?? n['overflow'], oy = n['overflow-y'] ?? n['overflow'];
    bool hides(String? o) => o != null && o != 'visible' && o != 'clip';
    return (hides(ox) || hides(oy)) && _display(n) == 'inline-block';
  }

  String _controlKind(Node n) => '${n.control?['kind'] ?? n.attrs['type'] ?? n.tag}'.toLowerCase();

  /// A valid floating-point number (HTML 2.3.4.3): `NaN`, `+5` and `5px` are none.
  static final _htmlNumberRx = RegExp(r'^-?(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?$');

  /// The number [raw], an attribute or a value the page was read with, is to a
  /// browser. Null where it is none, or one a double has no room for.
  static double? _htmlNumber(Object? raw) {
    final v = switch (raw) {
      final num v => v.toDouble(),
      final String s when _htmlNumberRx.hasMatch(s) => double.parse(s),
      _ => double.nan,
    };
    // Adding 0 leaves no negative one.
    return v.isFinite ? v + 0.0 : null;
  }

  /// [v] as written in Dart, with all its digits.
  static Lit _exactNumber(double v) => Lit(v == v.roundToDouble() && v.abs() < 1e15 ? '${v.toInt()}' : '$v');

  /// What `<input type=range>` slides over and where it stands (HTML
  /// 4.10.5.1.13). A `max` below the `min` is the `min`. The value is held
  /// between them and goes to the nearest step, the higher of two. Its steps
  /// are counted from the `min` written out, or else from the `value`, and
  /// `any` is a step of 0: none. A double has room for how far apart they are.
  ({double min, double max, double step, double value}) _rangeOf(Node n) {
    const room = double.maxFinite / 2;
    final leastGiven = _htmlNumber(n.attrs['min'])?.clamp(-room, room), written = _htmlNumber(n.attrs['value']);
    final least = leastGiven ?? 0.0;
    final most = math.max(least, (_htmlNumber(n.attrs['max']) ?? 100.0).clamp(-room, room));
    final stepGiven = _htmlNumber(n.attrs['step']) ?? 0.0;
    final step = n.attrs['step']?.toLowerCase() == 'any'
        ? 0.0
        : stepGiven > 0
        ? stepGiven
        : 1.0;
    var value = (_htmlNumber(n.control?['value']) ?? written ?? least / 2 + most / 2).clamp(least, most);
    if (step > 0) {
      final base = leastGiven ?? written ?? 0.0;
      // A count that comes out a hair under a whole one is that one.
      const hair = 1e-9;
      final first = ((least - base) / step - hair).ceilToDouble(), last = ((most - base) / step + hair).floorToDouble();
      final nearest = ((value - base) / step + 0.5 + hair).floorToDouble();
      if (first <= last && nearest.isFinite) {
        // Without the error of the sum: 0.1 * 3 is 0.3.
        final stepped = double.parse((base + nearest.clamp(first, last) * step).toStringAsPrecision(15));
        value = stepped.clamp(least, most);
      }
    }
    return (min: least, max: most, step: step, value: value);
  }

  (List<({String label, String value, bool disabled})>, int)? _selectOptions(Node n) {
    final raw = n.control?['options'];
    if (raw is! List || raw.isEmpty) return null;
    final opts = <({String label, String value, bool disabled})>[];
    var initIdx = -1;
    for (final item in raw) {
      if (item is String) {
        opts.add((label: item, value: item, disabled: false));
        continue;
      }
      if (item is! Map) continue;
      final label = '${item['label'] ?? item['value'] ?? ''}'.trim();
      if (item['selected'] == true) initIdx = opts.length;
      opts.add((label: label, value: '${item['value'] ?? label}', disabled: item['disabled'] == true));
    }
    if (initIdx < 0 && n.control?['value'] != null) {
      initIdx = opts.indexWhere((o) => !o.disabled && o.value == n.control!['value']);
    }
    if (initIdx < 0) initIdx = opts.indexWhere((o) => !o.disabled);
    return opts.isEmpty ? null : (opts, math.max(0, initIdx));
  }

  X? _firstGradientColor(String? bgImage) {
    if (bgImage == null || bgImage == 'none') return null;
    final m = RegExp(r'rgba?\([^)]+\)|#[0-9a-fA-F]{3,8}').firstMatch(bgImage);
    return m == null ? null : _color(m[0]);
  }

  /// Whether [n] is rendered as a text-bearing control line (with an alphabetic
  /// text baseline), independent of widget construction.
  bool _hasTextControlLine(Node n) {
    final c = n.control;
    if (c == null) return false;
    final kind = _controlKind(n);
    if (n.tag == 'input' &&
        kind == 'file' &&
        !_isSrHiddenInput(n) &&
        !((px(n['width']) ?? 99) <= 2 && (px(n['height']) ?? 99) <= 2)) {
      return true;
    }
    return n.tag == 'textarea' || n.tag == 'select' || (n.tag == 'input' && _lineInputs.contains(kind));
  }

  /// Side-effect-free predicate mirroring `_controlLine(n) != null` without
  /// constructing widgets or querying layout helpers (preventing recursion
  /// cycles between `_controlLine`, `_widthFromAbove`, and `_leastZero`).
  bool _hasControlLine(Node n) {
    if (!options.referenceOnly &&
        (n.tag == 'progress' || n.tag == 'meter') &&
        n.kids.isEmpty &&
        (n['background-image'] ?? 'none') == 'none') {
      final isProgress = n.tag == 'progress';
      final hasValAttr = n.attrs.containsKey('value') || (n.control != null && n.control!['value'] != null);
      if (!isProgress || hasValAttr) return true;
    }
    final c = n.control;
    if (c == null) return false;
    final kind = _controlKind(n);
    if (n.tag == 'input' &&
        (kind == 'checkbox' || kind == 'radio') &&
        !options.referenceOnly &&
        (n['appearance'] ?? 'auto') != 'none' &&
        !_isSrHiddenInput(n)) {
      return true;
    }
    if (n.tag == 'input' && kind == 'range' && !options.referenceOnly && !_isDisabled(n) && !_isSrHiddenInput(n)) {
      return true;
    }
    return _hasTextControlLine(n);
  }

  /// What a control shows on its one line (a textarea, its lines): the
  /// value, a select's chosen option, or the placeholder in its
  /// `::placeholder` colour; null for a control that draws no text.
  X? _controlLine(Node n) {
    // HTML5 `<progress>` and `<meter>` (HTML §§4.10.13–14): render determinate
    // value bars using stock Flutter `Align` + `FractionallySizedBox` + `ColoredBox`
    // with Flutter semantics. Indeterminate progress has no numeric value.
    if (!options.referenceOnly &&
        (n.tag == 'progress' || n.tag == 'meter') &&
        n.kids.isEmpty &&
        (n['background-image'] ?? 'none') == 'none') {
      final isProgress = n.tag == 'progress';
      final hasValAttr = n.attrs.containsKey('value') || (n.control != null && n.control!['value'] != null);
      final indeterminate = isProgress && !hasValAttr;
      double? numAttr(String key) {
        final ctrlVal = n.control?[key];
        return _htmlNumber(ctrlVal is num ? ctrlVal : n.attrs[key]);
      }

      final double frac;
      final String? meterRegion;
      if (isProgress) {
        final rawMax = numAttr('max');
        final maxVal = (rawMax != null && rawMax > 0) ? rawMax : 1.0;
        final val = (numAttr('value') ?? 0.0).clamp(0.0, maxVal);
        frac = val / maxVal;
        meterRegion = null;
      } else {
        final minVal = numAttr('min') ?? 0.0;
        final maxVal = math.max(minVal, numAttr('max') ?? math.max(minVal, 1.0));
        final val = (numAttr('value') ?? 0.0).clamp(minVal, maxVal);
        final low = (numAttr('low') ?? minVal).clamp(minVal, maxVal);
        final high = math.max(low, (numAttr('high') ?? maxVal).clamp(minVal, maxVal));
        final opt = (numAttr('optimum') ?? (minVal + maxVal) / 2).clamp(minVal, maxVal);
        frac = maxVal > minVal ? (val - minVal) / (maxVal - minVal) : 0.0;
        if (opt < low) {
          meterRegion = val <= low ? 'optimum' : (val <= high ? 'suboptimum' : 'even-less-good');
        } else if (high < opt) {
          meterRegion = high <= val ? 'optimum' : (low <= val ? 'suboptimum' : 'even-less-good');
        } else {
          meterRegion = (low <= val && val <= high) ? 'optimum' : 'suboptimum';
        }
      }
      final partStyle = n.parts?[isProgress ? 'progress-value' : 'meter-$meterRegion'];
      final trackPart = n.parts?[isProgress ? 'progress-bar' : 'meter-bar'];
      final defaultBarHex = isProgress
          ? '0xFF0075FF'
          : switch (meterRegion) {
              'suboptimum' => '0xFFF59E0B',
              'even-less-good' => '0xFFEF4444',
              _ => '0xFF4CAF50',
            };
      final barColor =
          _color(partStyle?['background-color']) ??
          _color(n['accent-color']) ??
          (isProgress ? _color(n['color']) : null) ??
          Call('Color', pos: [Lit(defaultBarHex)]);
      final trackBgRaw = trackPart?['background-color'];
      final trackBg =
          _color(trackBgRaw ?? n['background-color']) ??
          (isProgress ? Call('Color', pos: [const Lit('0x33767676')]) : null);
      final trackRadiusPx =
          parseRadiusLen(trackPart?['border-top-left-radius'] ?? n['border-top-left-radius'])?.px ??
          (isProgress ? 4.0 : 0.0);
      final cw = _bb(n, 'width', horizontal: true);
      final ch = _bb(n, 'height', horizontal: false);
      final boundedW =
          (cw != null && cw.isPx) ||
          (cw != null && cw.share != null && _display(n) == 'block' && _widthFromAbove(n, forLayout: true));
      final boundedH = ch != null && ch.isPx;
      final fs = px((n.text ?? _inheritedText(n))['font-size']) ?? 16.0;
      final defaultW = isProgress ? fs * 10 : fs * 5;
      final defaultH = fs;
      X bar = indeterminate
          ? Call(
              'LinearProgressIndicator',
              named: {
                'color': barColor,
                'backgroundColor': Call('Color', pos: [const Lit('0x00000000')]),
              },
            )
          : frac <= 0
          ? Call('SizedBox.shrink')
          : Call(
              'Align',
              named: {
                'alignment': const Lit('AlignmentDirectional.centerStart'),
                'child': Call(
                  'FractionallySizedBox',
                  named: {
                    'widthFactor': nx(double.parse(frac.toStringAsFixed(4))),
                    'heightFactor': const Lit('1'),
                    'child': Call('ColoredBox', named: {'color': barColor}),
                  },
                ),
              },
            );
      if (trackBg != null) {
        if (trackRadiusPx > 0) {
          final radX = Call(
            'BorderRadius.all',
            pos: [
              Call('Radius.circular', pos: [nx(trackRadiusPx)]),
            ],
          );
          if (frac > 0 || indeterminate) {
            bar = Call('ClipRRect', named: {'borderRadius': radX, 'child': bar});
          }
          bar = Call(
            'DecoratedBox',
            named: {
              'decoration': Call('BoxDecoration', named: {'color': trackBg, 'borderRadius': radX}),
              'child': bar,
            },
          );
        } else {
          bar = Call('ColoredBox', named: {'color': trackBg, 'child': bar});
        }
      }
      if (!boundedW || !boundedH) {
        bar = Call(
          'SizedBox',
          named: {if (!boundedW) 'width': nx(defaultW), if (!boundedH) 'height': nx(defaultH), 'child': bar},
        );
      }
      final ariaLabel = n.label?.trim();
      final labelArg = ariaLabel != null && ariaLabel.isNotEmpty ? Lit.string(ariaLabel) : null;
      return Call(
        'Semantics',
        named: {
          if (labelArg != null) 'label': labelArg,
          if (!indeterminate) 'value': Lit(str('${(frac * 100).round()}%')),
          'child': bar,
        },
        ctorConst: false,
      );
    }

    final c = n.control;
    if (c == null) return null;
    final kind = _controlKind(n);
    if (n.tag == 'input' &&
        (kind == 'checkbox' || kind == 'radio') &&
        !options.referenceOnly &&
        (n['appearance'] ?? 'auto') != 'none' &&
        !_isSrHiddenInput(n)) {
      final customAccent = _color(n['accent-color']);
      final isDefaultAccent = customAccent == null || customAccent.render(false) == 'const Color(0xFF0075FF)';
      final hasAccentVariant = _variesProp(n, 'accent-color');
      final isDisabled = _isDisabled(n);
      final ariaLabel = n.label?.trim();
      final labelArg = ariaLabel != null && ariaLabel.isNotEmpty ? Lit.string(ariaLabel) : null;
      final isRadio = kind == 'radio';
      Call buildControl(X stateExpr) {
        final control = Call(
          isRadio ? 'HtmlRadio' : 'HtmlCheckbox',
          named: {
            if (isRadio) 'selected': stateExpr else 'checked': stateExpr,
            if (!isDefaultAccent || hasAccentVariant)
              'accentColor': customAccent ?? Call('Color', pos: [const Lit('0xFF0075FF')]),
            if (labelArg != null) 'label': labelArg,
            if (isDisabled) 'enabled': const Lit('false'),
          },
        );
        // It fills its box. A share of a height that layout alone gives
        // ([_controlSize]) is that box where its container hands it on, and
        // `auto` where it does not (CSS 2.1 10.5).
        return parseLen(n['height'])?.share == null
            ? control
            : Call('LimitedBox', named: {'maxHeight': nx(_nativeTick), 'child': control});
      }

      final initChecked = c['checked'] == true || n.attrs.containsKey('checked');
      final isChecked =
          n.active.any((k) => k == '${n.id}:checked' || k.endsWith(' ${n.id}:checked')) ||
          (initChecked && !n.active.any((k) => k == '${n.id}:not(:checked)' || k.endsWith(' ${n.id}:not(:checked)')));
      final orig = (n.id == null ? null : _origin[n.id]) ?? n;
      final selfCheckedInStates =
          n.id != null &&
          orig.states.keys.any((k) => k.contains('${n.id}:checked') || k.contains('${n.id}:not(:checked)'));
      final inRadioGroup =
          isRadio &&
          n.id != null &&
          (() {
            final rname = n.attrs['name']?.trim();
            if (rname == null || rname.isEmpty) return false;
            final formId = _enclosingForm(n)?.id ?? '';
            var total = 0;
            var enabledPeers = 0;
            for (final e in _elements) {
              if (e.tag == 'input' &&
                  (e.attrs['type'] ?? '').toLowerCase() == 'radio' &&
                  e.attrs['name']?.trim() == rname &&
                  (_enclosingForm(e)?.id ?? '') == formId) {
                total++;
                if (!_isDisabled(e)) enabledPeers++;
              }
            }
            return total >= 2 && enabledPeers >= 1;
          })();
      if (options.states && !options.keys && (!isDisabled || inRadioGroup) && n.id != null && !selfCheckedInStates) {
        final flipKey = initChecked ? '${n.id}:not(:checked)' : '${n.id}:checked';
        final holder = _so(n.id!);
        _stateHolders.add(holder);
        _usesStates = true;
        return buildControl(
          Call(
            'context.stateOf',
            pos: [
              Lit.string(holder),
              Lit('$initChecked'),
              MapX([_sk(flipKey)], [Lit('${!initChecked}')]),
            ],
            ctorConst: false,
          ),
        );
      }
      return buildControl(Lit('$isChecked'));
    }
    if (n.tag == 'input' && kind == 'range' && !options.referenceOnly && !_isDisabled(n) && !_isSrHiddenInput(n)) {
      final range = _rangeOf(n);
      final bgImg = n['background-image'];
      final accent =
          _color(n.parts?['slider-thumb']?['background-color']) ??
          _color(n['accent-color']) ??
          _firstGradientColor(bgImg);
      final hasGradientBg = bgImg != null && bgImg != 'none';
      final trackBg = _color(n['background-color']);
      final isNative = (n['appearance'] ?? 'auto') != 'none';
      final rawBg = n['background-color']?.trim().toLowerCase();
      final isDefaultNativeBg =
          rawBg == null ||
          rawBg == 'rgb(255, 255, 255)' ||
          rawBg == 'rgba(255, 255, 255, 1)' ||
          rawBg == '#ffffff' ||
          rawBg == '#fff' ||
          rawBg == 'white' ||
          rawBg == 'transparent' ||
          rawBg == 'rgba(0, 0, 0, 0)';
      final hasRangeVariant =
          _variesProp(n, 'appearance') || _variesProp(n, 'background-color') || _variesProp(n, 'background-image');
      final hasSolidCustomTrack = !isNative && !hasGradientBg && trackBg != null;
      final showTrackColor = isNative && trackBg != null && !isDefaultNativeBg;
      final rangeMeta = _formFieldMeta(n);
      return Call(
        'HtmlRangeInput',
        named: {
          if (range.min != 0) 'min': _exactNumber(range.min),
          if (range.max != 100) 'max': _exactNumber(range.max),
          'initialValue': _exactNumber(range.value),
          if (range.step != 1) 'step': _exactNumber(range.step),
          'accentColor': accent,
          'trackColor': _color(n.parts?['slider-track']?['background-color']) ?? (showTrackColor ? trackBg : null),
          if (hasRangeVariant || isNative) 'thumbSize': isNative ? const Lit('16') : const Lit('18'),
          if (hasRangeVariant || isNative || hasSolidCustomTrack)
            'solidThumb': (isNative || hasSolidCustomTrack) ? const Lit('true') : const Lit('false'),
          if (hasRangeVariant || isNative || (!hasGradientBg && trackBg == null))
            'paintTrackAtRest': (isNative || (!hasGradientBg && trackBg == null))
                ? const Lit('true')
                : const Lit('false'),
          if (hasRangeVariant || hasSolidCustomTrack)
            'paintTrackOnDrag': hasSolidCustomTrack ? const Lit('false') : const Lit('true'),
          if (rangeMeta != null) 'fieldName': Lit.string(rangeMeta.name),
          if (rangeMeta != null && rangeMeta.order != 0) 'fieldOrder': Lit('${rangeMeta.order}'),
          'onChanged': ?_changeTap(n),
        },
      );
    }
    if (n.tag == 'input' &&
        kind == 'file' &&
        !_isSrHiddenInput(n) &&
        !((px(n['width']) ?? 99) <= 2 && (px(n['height']) ?? 99) <= 2)) {
      final fb = n.fileButton;
      final t = n.text ?? _inheritedText(n);
      final btnStyle = fb != null
          ? <String, String>{
              ...fb.style,
              'display': 'inline-flex',
              'align-items': 'center',
              'justify-content': 'center',
              'box-sizing': 'border-box',
              'white-space': 'nowrap',
            }
          : <String, String>{
              'display': 'inline-flex',
              'align-items': 'center',
              'justify-content': 'center',
              'box-sizing': 'border-box',
              'background-color': 'rgb(239, 239, 239)',
              'border-top-width': '1px',
              'border-right-width': '1px',
              'border-bottom-width': '1px',
              'border-left-width': '1px',
              'border-top-style': 'solid',
              'border-right-style': 'solid',
              'border-bottom-style': 'solid',
              'border-left-style': 'solid',
              'border-top-color': 'rgb(118, 118, 118)',
              'border-right-color': 'rgb(118, 118, 118)',
              'border-bottom-color': 'rgb(118, 118, 118)',
              'border-left-color': 'rgb(118, 118, 118)',
              'border-top-left-radius': '2px',
              'border-top-right-radius': '2px',
              'border-bottom-right-radius': '2px',
              'border-bottom-left-radius': '2px',
              'padding-top': '1px',
              'padding-bottom': '1px',
              'padding-left': '6px',
              'padding-right': '6px',
              'margin-right': '4px',
              'white-space': 'nowrap',
            };
      final btnText = fb?.text ?? <String, String>{...t, 'color': btnStyle['color'] ?? 'rgb(0, 0, 0)'};
      final btnMarginR = px(btnStyle['margin-right'] ?? '') ?? 4.0;
      btnStyle.remove('margin-right');
      btnStyle.remove('margin-left');
      btnStyle.remove('margin-top');
      btnStyle.remove('margin-bottom');
      final btnNode = Node(
        id: null,
        tag: 'button',
        name: null,
        attrs: const {},
        style: btnStyle,
        text: {...btnText, 'white-space': 'pre', 'white-space-collapse': 'preserve', 'text-wrap-mode': 'nowrap'},
        svg: null,
        parent: n,
      )..kids.add(Run(n.attrs.containsKey('multiple') ? 'Choose Files' : 'Choose File'));
      final statusNode = Node(
        id: null,
        tag: 'span',
        name: null,
        attrs: const {},
        style: const {'display': 'block'},
        text: {
          ...t,
          'line-height': '${fmt(_lineHeightPx(t))}px',
          'white-space': 'pre',
          'white-space-collapse': 'preserve',
          'text-wrap-mode': 'nowrap',
        },
        svg: null,
        parent: n,
      )..kids.add(Run('No file chosen'));
      final btnW = _box(btnNode, const Ctx(Parent.row));
      final statusW = Call('Flexible', named: {'child': _text(statusNode, statusNode.kids)});
      return Call(
        'Row',
        named: {
          'mainAxisSize': const Lit('MainAxisSize.min'),
          'crossAxisAlignment': const Lit('CrossAxisAlignment.center'),
          'children': ListX([
            btnW,
            if (btnMarginR > 0) Call('SizedBox', named: {'width': nx(btnMarginR)}),
            statusW,
          ]),
        },
      );
    }
    final area = n.tag == 'textarea';
    if (!area && n.tag != 'select' && !(n.tag == 'input' && _lineInputs.contains(kind))) return null;
    var value = '${(n.tag == 'select' ? c['selectedLabel'] : c['value']) ?? ''}';
    if (kind == 'password') value = '•' * value.length;
    // HTML §4.10.5.1.12: `<input type="date">` stores ISO YYYY-MM-DD but renders
    // in locale short form (en-US MM/DD/YYYY in Chrome).
    if (kind == 'date') {
      final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value.trim());
      if (m != null) value = '${m[2]}/${m[3]}/${m[1]}';
    }
    final placeholder = '${c['placeholder'] ?? ''}';
    final hint = value.isEmpty && placeholder.isNotEmpty;
    final t = n.text ?? _inheritedText(n);
    final ph = n.placeholder;
    final ch = _bb(n, 'height', horizontal: false);
    final ctlLh = _lineHeightPx(t);
    final ctlFracOffGrid = !options.referenceOnly &&
        (area || ch == null || ch.isAuto) &&
        (ctlLh - ctlLh.roundToDouble()).abs() >= 0.15;
    final isDateLikeKind = const {'date', 'time', 'datetime-local', 'month', 'week'}.contains(kind);
    final ctlConstrainedSingleLine =
        ctlFracOffGrid && !area && !isDateLikeKind && ctlLh.floorToDouble() >= 1.0 && !_needsBaselineForSingleLine(n);
    final line = Node(
      id: null,
      tag: 'div',
      name: null,
      attrs: const {},
      style: const {'display': 'block'},
      text: {
        ...t,
        // `normal` as Blink takes it: the face's rounded ascent and descent.
        // Single-line auto-height controls promoted to `ConstrainedBox(minHeight: ctlLh)`
        // use floored line-height inside so Skia cannot overshoot `ctlLh` at 1.0x.
        'line-height': '${fmt(ctlConstrainedSingleLine ? ctlLh.floorToDouble() : ctlLh)}px',
        if (!area) ...{'white-space': 'pre', 'white-space-collapse': 'preserve', 'text-wrap-mode': 'nowrap'},
        if (hint) 'color': ph?.text?['color'] ?? ph?['color'] ?? 'rgb(117, 117, 117)',
        if (const {'submit', 'button', 'reset'}.contains(kind)) 'text-align': 'center',
      },
      svg: null,
      parent: n,
    );
    // An empty one is a line tall all the same.
    line.kids.add(Run(hint ? placeholder : (value.isEmpty ? '\u{200b}' : value)));
    var text = _text(line, line.kids);
    // Skia rounds a control's fractional line-height (e.g.
    // `16px * 1.4 = 22.4px` -> `22px`, `<textarea>` `14px * 1.4 = 19.6px` -> `20px`),
    // causing cumulative drift across stacked form fields and multiline textareas.
    // Lower single-line auto-height controls to stock `ConstrainedBox(minHeight: ctlLh)`
    // when no baseline row depends on them, keeping `LineBox` for `<textarea>` and baseline rows.
    if (!options.referenceOnly) {
      bool isSizedLine(X x) =>
          x is Call &&
          (x.name == 'LineBox' ||
              x.name == 'ConstrainedBox' ||
              ((x.name == 'IntrinsicWidth' || x.name == 'Transform.translate') &&
                  x.named['child'] != null &&
                  isSizedLine(x.named['child']!)));
      final alreadyLineBox = isSizedLine(text);
      if (!alreadyLineBox && ctlFracOffGrid) {
        if (ctlConstrainedSingleLine) {
          text = Call(
            'ConstrainedBox',
            named: {
              'constraints': Call('BoxConstraints', named: {'minHeight': nx(double.parse(ctlLh.toStringAsFixed(4)))}),
              'child': text,
            },
          );
        } else if (!_wholeLines) {
          final (a, d, _, _) = _fontBox(t);
          final half = ((ctlLh - a - d) / 2).floorToDouble();
          _usesCssBox = true;
          text = _cssBox(
            Call(
              'LineBox',
              named: {
                'keepWords': const Lit('false'),
                'lineHeight': nx(double.parse(ctlLh.toStringAsFixed(4))),
                'ascent': nx(double.parse((a + half).toStringAsFixed(4))),
                'child': text,
              },
            ),
            'fractional-line-height',
          );
        }
      }
      // Blink renders a native calendar picker indicator on the trailing edge of
      // date/month/week/datetime-local inputs even with `appearance: none`,
      // unless suppressed by `::-webkit-calendar-picker-indicator { display: none }`.
      if (n.tag == 'input' && const {'date', 'month', 'week', 'datetime-local'}.contains(kind)) {
        final pickerPart = n.parts?['calendar-picker-indicator'];
        final hidePicker =
            pickerPart != null &&
            (pickerPart['display'] == 'none' ||
                pickerPart['visibility'] == 'hidden' ||
                (_opacity(pickerPart['opacity']) ?? 1.0) <= 0.01);
        final cw = _bb(n, 'width', horizontal: true);
        final mw = _bb(n, 'max-width', horizontal: true);
        final insetH = (_padding(n) + _border(n)).h;
        final ancRoomW = _ancestorRoomW(n, allowRootFloor: false, bandFloor: true);
        final double? ownW = cw == null
            ? null
            : (cw.isPx
                  ? cw.px
                  : (cw.share != null && cw.px == 0 && !cw.viewport && ancRoomW != null ? ancRoomW * cw.share! : null));
        final double? capW = mw == null || mw.keyword == 'none'
            ? null
            : (mw.isPx
                  ? mw.px
                  : (mw.share != null && mw.px == 0 && !mw.viewport && ancRoomW != null ? ancRoomW * mw.share! : null));
        double? effOuterW = ownW;
        if (capW != null) effOuterW = effOuterW == null ? capW : math.min(effOuterW, capW);
        final double? innerCapW = effOuterW != null
            ? effOuterW - insetH
            : (ancRoomW != null ? ancRoomW - insetH : null);
        final tooNarrow = innerCapW != null && innerCapW < 24.0;
        if (!hidePicker && !tooNarrow) {
          final iconColor = _color(pickerPart?['color']) ?? (c['nativeColor'] == true ? null : _color(n['color']));
          final icon = Call('HtmlDatePickerIcon', named: {'color': iconColor});
          final boundedW = _widthFromAbove(n, forLayout: true);
          text = Call('HtmlDateField', named: {if (boundedW) 'expand': const Lit('true'), 'icon': icon, 'child': text});
        }
      }
      // Blink UA stylesheet (`input::-webkit-datetime-edit-fields-wrapper`):
      // temporal picker inputs wrap their editable fields with `padding: 1px 0`
      // (+2px vertical content height when `height: auto`).
      if ((ch == null || ch.isAuto) &&
          n.tag == 'input' &&
          const {'date', 'time', 'month', 'week', 'datetime-local'}.contains(kind)) {
        text = Call(
          'Padding',
          named: {
            'padding': Call('EdgeInsets.symmetric', named: {'vertical': nx(1)}),
            'child': text,
          },
        );
      }
    }
    final editable =
        !options.referenceOnly &&
        !_isDisabled(n) &&
        !n.attrs.containsKey('readonly') &&
        (area ||
            (n.tag == 'input' && const {'text', 'email', 'password', 'search', 'tel', 'url', 'number'}.contains(kind)));
    if (editable) {
      final align = switch (t['text-align']) {
        'center' || '-webkit-center' => 'TextAlign.center',
        'right' || 'end' || '-webkit-right' => 'TextAlign.right',
        'justify' => 'TextAlign.justify',
        _ => null,
      };
      final owned = n.id != null && options.states ? _owned[n.id] : null;
      final ownerName = n.id != null ? _so(n.id!) : null;
      X? onFocusChanged;
      if (ownerName != null && owned != null && (owned.contains('focus') || owned.contains('focus-within'))) {
        _usesStates = true;
        onFocusChanged = Fn(
          'hasFocus',
          Call(
            'CssStates.setOwnerState',
            pos: [const Lit('context'), Lit(str(ownerName)), const Lit("'focus'"), const Lit('hasFocus')],
            ctorConst: false,
          ),
        );
      }
      X? onEmptyChanged;
      if (ownerName != null &&
          owned != null &&
          (owned.contains('placeholder-shown') || owned.contains('not(:placeholder-shown)'))) {
        _usesStates = true;
        final neg = owned.contains('not(:placeholder-shown)');
        onEmptyChanged = Fn(
          'isEmpty',
          Call(
            'CssStates.setOwnerState',
            pos: [
              const Lit('context'),
              Lit(str(ownerName)),
              Lit(str(neg ? 'not(:placeholder-shown)' : 'placeholder-shown')),
              Lit(neg ? '!isEmpty' : 'isEmpty'),
            ],
            ctorConst: false,
          ),
        );
      }
      final kbType = switch (kind) {
        'email' => 'TextInputType.emailAddress',
        'number' => 'TextInputType.number',
        'tel' => 'TextInputType.phone',
        'url' => 'TextInputType.url',
        _ => null,
      };
      final textMeta = _formFieldMeta(n);
      final textLabel = n.label?.trim();
      text = Call(
        'HtmlTextInput',
        named: {
          'restChild': text,
          if (value.isNotEmpty) 'initialValue': Lit.string(value),
          if (placeholder.isNotEmpty) 'placeholder': Lit.string(placeholder),
          'style': _textStyle(t, emoji: false, node: n),
          if (align != null) 'textAlign': Lit(align),
          if (kind == 'password') 'obscureText': const Lit('true'),
          if (area) 'multiline': const Lit('true'),
          if (kbType != null) 'keyboardType': Lit(kbType),
          if (textMeta != null) 'fieldName': Lit.string(textMeta.name),
          if (textMeta != null && textMeta.order != 0) 'fieldOrder': Lit('${textMeta.order}'),
          if (textLabel != null && textLabel.isNotEmpty) 'label': Lit.string(textLabel),
          if (onFocusChanged != null) 'onFocusChanged': onFocusChanged,
          if (onEmptyChanged != null) 'onEmptyChanged': onEmptyChanged,
          'onChanged': ?_changeTap(n),
          'onSubmitted': ?_enterTap(n),
        },
      );
    } else if (n.tag == 'select' &&
        !options.referenceOnly &&
        !n.attrs.containsKey('disabled') &&
        _selectOptions(n) != null) {
      final hasCustomBg = n['background-image'] != null && n['background-image'] != 'none';
      final nativeSelect = (n['appearance'] ?? 'auto') != 'none' && !hasCustomBg;
      text = Call(
        'HtmlSelectValue',
        named: {
          'restChild': text,
          'style': _textStyle(t, emoji: false, node: n),
          if (nativeSelect) 'showChevron': const Lit('true'),
        },
      );
      if (nativeSelect) {
        final h = _bb(n, 'height', horizontal: false);
        final minH = parseLen(n['min-height']);
        final autoH = (h == null || h.isAuto) && (minH == null || minH.isAuto || minH.isZero);
        text = Call(
          'Padding',
          named: {
            'padding': Call(
              'EdgeInsetsDirectional.fromSTEB',
              pos: [nx(4), nx(autoH ? 1 : 0), nx(0), nx(autoH ? 1 : 0)],
            ),
            'child': text,
          },
        );
        if (_rtl(n)) {
          text = Call('Directionality', named: {'textDirection': const Lit('TextDirection.rtl'), 'child': text});
        }
      }
    }
    // HTML §15.5.3 (single-line text/button input controls): the inner line box
    // is vertically centered inside the control's content box, carrying its
    // alphabetic baseline with it.
    if (!area && (n.tag == 'input' || (!options.referenceOnly && n.tag == 'select'))) {
      if (!options.referenceOnly) {
        final h = _bb(n, 'height', horizontal: false);
        final minH = parseLen(n['min-height']);
        if ((h == null || h.isAuto) && (minH == null || minH.isAuto || minH.isZero)) {
          return text;
        }
        if (h != null && h.isPx && h.px - (_padding(n) + _border(n)).v >= _lineHeightPx(t) - 0.01) {
          return Call(
            'Column',
            named: {
              'mainAxisAlignment': const Lit('MainAxisAlignment.center'),
              'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
              'children': ListX([text]),
            },
          );
        }
      }
      _usesCssBox = true;
      return _cssBox(
        Call(
          'FlexLine',
          named: {
            'direction': const Lit('Axis.vertical'),
            'mainAxisAlignment': const Lit('MainAxisAlignment.center'),
            'children': ListX([text]),
          },
        ),
        options.referenceOnly ? 'reference-path' : 'control-height-not-stated',
      );
    }
    return text;
  }

  /// The side of a native check box or radio.
  static const _nativeTick = 13.0;

  /// The height of the control [n] that is a share of its containing block's:
  /// in px where that is stated, and null, which is `auto`, where only its
  /// content sets it (CSS 2.1 10.5). Anything else is the height as written.
  String? _shareHeight(Node n) {
    final h = parseLen(n['height']);
    if (h?.share == null || _isAbs(n)) return n['height'];
    var block = n.parent;
    while (block != null && const {'inline', 'contents'}.contains(_display(block))) {
      block = block.parent;
    }
    if (_definiteContentHeight(block) case final basis?) return '${fmt(math.max(0, basis * h!.share! + h.px))}px';
    return block != null && _heldHeight(block) ? n['height'] : null;
  }

  /// A control's width and height where the page leaves them `auto`,
  /// written into its style: a text field 20 characters wide (Blink's
  /// average character, the face's x-height where its OS/2 average is not
  /// used), a check box or radio 13 px square, a range 129 by 16.
  void _controlSize(Node n) {
    final kind = _controlKind(n);
    bool auto(String p) => n[p] == null || n[p] == 'auto';
    final pad = _padding(n), bor = _border(n);
    final border = n['box-sizing'] == 'border-box';
    void set(String p, double content, double extra) {
      if (auto(p)) n.setUsedSize(p, '${fmt(content + (border ? extra : 0))}px');
    }

    final dx = pad.l + pad.r + bor.l + bor.r, dy = pad.t + pad.b + bor.t + bor.b;
    if (n.tag == 'input' && (kind == 'checkbox' || kind == 'radio')) {
      n.setUsedSize('height', _shareHeight(n) ?? 'auto');
      set('width', _nativeTick, dx);
      set('height', _nativeTick, dy);
      return;
    }
    if (n.tag == 'input' && kind == 'range') {
      set('width', 129, dx);
      set('height', 16, dy);
      return;
    }
    // HTML §15.5.14: `<textarea>` has an intrinsic block size of `rows` lines
    // (default 2) when `height: auto`, independent of whether `width` is auto.
    if (n.tag == 'textarea' && auto('height')) {
      final t = n.text ?? _inheritedText(n);
      final rows = math.max(1, int.tryParse(n.attrs['rows'] ?? '') ?? 2);
      set('height', rows * _lineHeightPx(t), dy);
    }
    final text =
        n.tag == 'textarea' ||
        (n.tag == 'input' && const {'text', 'email', 'password', 'search', 'tel', 'url', 'number'}.contains(kind));
    if (!text || !auto('width')) return;
    // CSS Flexbox 1 §9.4 step 11: a text form control with `width: auto` in a
    // column flex container stretches across the cross axis when cross alignment
    // is `stretch`/`normal` and neither horizontal margin is `auto`. Do not lock
    // its computed width to the 20-character intrinsic default there.
    final bp = _boxParent(n);
    if (bp != null &&
        _isFlexBox(bp) &&
        (bp['flex-direction'] ?? 'row').startsWith('column') &&
        !_isAbs(n) &&
        (n['margin-left'] != 'auto') &&
        (n['margin-right'] != 'auto')) {
      final self = n['align-self'];
      final align = (self == null || self == 'auto') ? (bp['align-items'] ?? 'normal') : self;
      if (align == 'normal' || align == 'stretch') return;
    }
    final t = n.text ?? _inheritedText(n);
    final size = px(t['font-size'] ?? '') ?? 13.333;
    final face = _face(t);
    final m = face == null ? null : fontMetrics(face.file);
    final cw = m == null || m.xHeight == 0 ? (size / 2).roundToDouble() : (m.xHeight * size / m.upem).roundToDouble();
    final cols = n.tag == 'textarea'
        ? (int.tryParse(n.attrs['cols'] ?? '') ?? 20)
        : (int.tryParse(n.attrs['size'] ?? '') ?? 20);
    stats.gap('control width from the face');
    set('width', n.tag == 'textarea' ? cols * cw : cols * cw + size.roundToDouble() - cw, dx);
  }
}

const _lineInputs = {
  'text', 'email', 'password', 'search', 'tel', 'url', 'number', //
  'date', 'time', 'month', 'week', 'datetime-local', //
  'submit', 'button', 'reset',
};
