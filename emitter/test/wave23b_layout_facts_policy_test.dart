/// Wave 23B: what the layout lowering knows of the room a box has, the two
/// policies it may follow, why each css_box widget is there, and the css_box
/// widgets that change no layout.
///
/// The pages are HTML, read by reader/. The live part lays them out in
/// flutter test in the fonts they name, 320 to 1440 px wide with text at 1.0,
/// 1.3 and 1.5 times its size, under both policies.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _exact = LayoutPolicy.chromeExact, _grows = LayoutPolicy.responsive;
const _widths = [320, 360, 390, 430, 600, 768, 1024, 1440];
const _scales = [1.0, 1.3, 1.5];

void main() {
  late Directory tmp;
  final pages = <String, Page>{};

  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('h2f_wave23b_');
    await _writeFonts('${tmp.path}/site/fonts');
    final html = {..._units, ..._held, for (final (i, body) in _battery(seed: 23, count: 18).indexed) 'battery_$i': body};
    pages.addAll(await _read(html, tmp));
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Emitter emit(String id, [LayoutPolicy policy = _exact]) => LayoutPolicyConfig.run(
    policy,
    () => Emitter(pages[id]!, Tokens(), options: const Options(plain: true, verifyIr: true))..lower(),
  );
  String code(String id, [LayoutPolicy policy = _exact]) => LayoutPolicyConfig.run(policy, () => emit(id, policy).render());

  group('facts', () {
    test('what is not known does not fit', () {
      expect(FitFact.of(10, 20), FitFact.proven);
      expect(FitFact.of(20, 10), FitFact.refuted);
      expect(FitFact.of(null, 20), FitFact.unknown);
      expect(FitFact.of(10, null), FitFact.unknown);
      expect(FitFact.proven.and(FitFact.unknown), FitFact.unknown);
      expect(FitFact.unknown.and(FitFact.refuted), FitFact.refuted);
      expect(FitFact.proven.and(FitFact.proven), FitFact.proven);
    });

    test('a column of a fixed height in a FlexLine cell is held to it, and nothing in it expands', () {
      final exact = code('tiles');
      expect(exact, contains('FlexLine('));
      expect(exact, contains('OverflowBox('));
      expect(exact, isNot(contains('Expanded(')));
      expect(exact, isNot(contains('Spacer(')));
    });

    test('what the boxes round a box leave of a fixed height is known to it', () {
      for (final id in _held.keys) {
        expect(code(id), contains('OverflowBox('), reason: id);
      }
    });

    test('auto margins part a column that larger text may fill without a Spacer', () {
      for (final policy in LayoutPolicy.values) {
        final pane = code('grown_panes', policy);
        expect(pane, isNot(contains('Spacer(')));
        for (final along in const ['spaceBetween', 'end', 'center']) {
          expect(pane, contains('mainAxisAlignment: .$along'), reason: policy.name);
        }
        expect(pane, contains('OverflowBox('));
        // As tall as its content, a row leaves every column in it room.
        expect(code('level_cards', policy), contains('Spacer()'));
        expect(code('level_cards', policy), isNot(contains('OverflowBox(')));
      }
    });

    test('a row that may be less than its content is as deep as its grid, another as its content', () {
      final past = RegExp(r'OverflowBox\([^()]*child: (?:IntrinsicHeight\(\s*child: )?Row\(');
      for (final policy in LayoutPolicy.values) {
        expect(code('zero_row', policy), isNot(contains(past)), reason: policy.name);
        expect(code('share_row', policy), contains(past), reason: policy.name);
      }
    });

    test('a word longer than its column of a stated width stands out of it whole', () {
      for (final policy in LayoutPolicy.values) {
        final word = code('stated_column', policy);
        expect(word, contains(RegExp(r"Text\(\s*'Performance'[^()]*softWrap: false")));
        expect(word, isNot(contains(RegExp(r"Text\(\s*'Plan'[^()]*softWrap: false"))));
        expect(word, isNot(contains('LineBox(')));
      }
    });

    test('a row whose room is not known is not a bare Row', () {
      expect(code('half_rows'), contains('FlexLine('));
    });

    test('a cell placed by the name of an area has the width of its columns', () {
      expect(code('named_area'), isNot(contains('FlexLine(')));
      expect(code('named_area', _grows), contains('flex: 23'));
    });

    test('a row as wide as what it scrolls keeps its scroll view and is a Row', () {
      for (final policy in LayoutPolicy.values) {
        final scroller = code('scroller', policy);
        expect(scroller, contains('scrollDirection: .horizontal'));
        expect(scroller, contains(RegExp(r'Row\(\s*mainAxisSize: \.min')));
      }
    });

    test('a grid in a FlexLine, which measures its cells, asks no LayoutBuilder for its columns', () {
      for (final policy in LayoutPolicy.values) {
        final grid = code('grid_in_line', policy);
        expect(grid, contains('FlexLine('));
        expect(grid, isNot(contains('LayoutBuilder(')));
      }
    });

    test('a row in a FlexLine whose width nothing else asks for is still a Row', () {
      final lines = [for (final key in emit('row_in_line').stats.cssBox.keys) if (key.startsWith('FlexLine: ')) key];
      expect(lines, ['FlexLine: column: least-height']);
    });
  });

  group('policy', () {
    test('Chrome is the default, by name or in a zone', () {
      expect(LayoutPolicyConfig.parse(null), _exact);
      expect(LayoutPolicyConfig.parse(''), _exact);
      expect(LayoutPolicyConfig.parse('responsive'), _grows);
      expect(() => LayoutPolicyConfig.parse('fluid'), throwsArgumentError);
      expect(LayoutPolicyConfig.run(_grows, () => LayoutPolicyConfig.policy), _grows);
      expect(LayoutPolicyConfig.run(_grows, () => LayoutPolicyConfig.run(_exact, () => LayoutPolicyConfig.policy)), _exact);
    });

    test('the table answers each choice once, and the reference output is Chrome in either', () {
      final exact = LayoutPolicyRules.of(_exact), grows = LayoutPolicyRules.of(_grows);
      expect(
        (exact.fixedHeight, exact.shares, exact.longestWord, exact.lineHeight),
        (FixedHeightRule.standsOut, ShareRule.byContent, LongestWordRule.held, LineHeightRule.onPixel),
      );
      expect(
        (grows.fixedHeight, grows.shares, grows.longestWord, grows.lineHeight),
        (FixedHeightRule.grows, ShareRule.byWeight, LongestWordRule.gives, LineHeightRule.textStyle),
      );
      expect(exact.irregular, grows.irregular);
      final reference = LayoutPolicyConfig.run(_grows, () => LayoutPolicyConfig.rulesFor(referenceOnly: true));
      expect(reference.policy, _exact);
    });

    test('a fixed height round text stands, or is the least the box has', () {
      final grown = code('tiles', _grows);
      expect(grown, contains('minHeight: 96'));
      expect(grown, isNot(contains('OverflowBox(')));
    });

    test('a grid row of a stated height is that high, or at least', () {
      expect(code('grid_rows'), contains('TrackSize.fixed(110)'));
      expect(code('grid_rows'), isNot(contains('TrackSize.between(')));
      final grown = code('grid_rows', _grows);
      expect(grown, contains(RegExp(r'TrackSize\.between\(TrackSize\.fixed\(110\), TrackSize\.auto,?\)')));
      expect(grown, isNot(contains('OverflowBox(')));
    });

    test('an auto margin in a line that nothing gives way in is a Spacer', () {
      final line = code('auto_margin', _grows);
      expect(line, contains('Spacer()'));
      expect(line, isNot(contains('FlexLine(')));
      expect(line, isNot(contains('Expanded(')));
    });

    test('a line shares its room by content, or by weight', () {
      expect(code('shares'), contains('FlexLine('));
      final weighed = code('shares', _grows);
      expect(weighed, isNot(contains('FlexLine(')));
      expect(weighed, contains('Flexible('));
    });

    test('a line height of a fraction of a pixel is a LineBox, or TextStyle.height', () {
      expect(code('fraction'), contains('LineBox('));
      expect(code('fraction', _grows), isNot(contains('LineBox(')));
    });

    test('broken words stay css_box in both', () {
      for (final policy in LayoutPolicy.values) {
        expect(emit('broken_words', policy).stats.cssBox.keys, anyElement(endsWith(': word-break-rule')));
      }
    });
  });

  group('reasons', () {
    test('of a widget are those of its place', () {
      expect(emit('shares').stats.cssBox.keys, contains('FlexLine: proportional-shrink'));
      expect(emit('fraction').stats.cssBox.keys, contains('LineBox: fractional-line-height'));
      // No rule for its words is stated: one is wider than its column.
      expect(emit('thin_columns').stats.cssBox.keys, contains('LineBox: word-past-its-cell'));
    });

    test('no css_box widget goes by its name alone', () {
      const generic = ['a flex line', 'a line of inline boxes', 'untagged'];
      const told = {
        'FlexLine', 'LineBox', 'Tracks', 'TableBox', 'InlineFlow', 'ShrinkWidth', 'RatioBox', 'FractionalConstraints', //
      };
      final bare = <String>{};
      for (final policy in LayoutPolicy.values) {
        for (final id in pages.keys) {
          for (final key in emit(id, policy).stats.cssBox.keys) {
            final [widget, ...rest] = key.split(': ');
            final why = rest.join(': ');
            if (why.isEmpty || generic.contains(why) || (told.contains(widget) && why == widget)) bare.add('$id $key');
          }
        }
      }
      expect(bare, isEmpty);
    });
  });

  group('wrappers that change no layout', () {
    test('max-width: 100% in a box that ends is not written', () {
      for (final policy in LayoutPolicy.values) {
        final button = code('full_max', policy);
        expect(button, isNot(contains('FractionalConstraints(')));
        expect(button, isNot(contains('IntrinsicHeight(')));
      }
    });

    test('a ratio is an AspectRatio where what is in it fits', () {
      for (final policy in LayoutPolicy.values) {
        final day = code('ratio', policy);
        expect(day, contains('AspectRatio('));
        expect(day, isNot(contains('RatioBox(')));
        expect(code('ratio_text', policy), contains('RatioBox('), reason: 'text that may outgrow the ratio makes the box higher');
      }
    });

    test('a box as wide as one line is an IntrinsicWidth', () {
      final cards = code('one_line');
      expect(cards, isNot(contains('ShrinkWidth(')));
    });

    test('a box that may be wider than the FlexLine it stands across keeps its ShrinkWidth', () {
      expect('ShrinkWidth('.allMatches(code('wrapping_cards')), hasLength(3));
      for (final policy in LayoutPolicy.values) {
        expect(code('wrapping_stack', policy), contains('FlexLine('), reason: policy.name);
        expect(code('wrapping_stack', policy), isNot(contains('IntrinsicWidth(')), reason: policy.name);
      }
    });

    test('what is in a cell as wide as its content tells its least width', () {
      expect(code('shrunk_cell'), contains('ShrinkWidth('));
      expect(code('shrunk_cell'), isNot(contains('IntrinsicWidth(')));
    });

    test('a column in the middle of its room is as high as it is laid out, not as it is asked to be', () {
      for (final policy in LayoutPolicy.values) {
        expect(code('centred_column', policy), contains('heightFactor: 1'));
        expect(code('centred_column', policy), isNot(contains('IntrinsicHeight(')));
      }
    });

    test('text in a WidgetSpan is made larger once', () {
      expect(code('inline_pill'), contains('MediaQuery.withNoTextScaling('));
    });
  });

  group('live', () {
    late final Map<LayoutPolicy, ({Map<String, int> cssBox, List<dynamic> found, int renders})> drawn;

    setUpAll(() async {
      final runs = await Future.wait([
        for (final policy in LayoutPolicy.values) _draw([...pages.values], policy, '${tmp.path}/wave23b_${policy.name.toLowerCase()}'),
      ]);
      drawn = Map.fromIterables(LayoutPolicy.values, runs);
    });

    for (final policy in LayoutPolicy.values) {
      test('${policy.name}: nothing overflows, 320 to 1440 px wide, with text at 1.0, 1.3 and 1.5', () {
        final (:cssBox, :found, :renders) = drawn[policy]!;
        expect(cssBox, isNotEmpty);
        expect(renders, (pages.length + 2) * _widths.length * _scales.length);
        final control = [for (final f in found) if ('${f['page']}'.startsWith('control')) f];
        expect(control, hasLength(2 * _widths.length * _scales.length), reason: 'the row and the column that are too small must be caught');
        final real = [for (final f in found) if (!'${f['page']}'.startsWith('control')) '${f['page']} ${f['width']} ${f['scale']}x ${f['message']}'];
        expect(real, isEmpty, reason: real.take(20).join('\n'));
      });
    }

    test('the responsive policy writes far fewer FlexLines and FlexCells, and no LineBox for a line height', () {
      int count(LayoutPolicy policy, String of) => drawn[policy]!.cssBox.entries.fold(0, (a, e) => a + (e.key.startsWith(of) ? e.value : 0));
      for (final widget in const ['FlexLine: ', 'FlexCell: ']) {
        final exact = count(_exact, widget), grows = count(_grows, widget);
        expect(exact, greaterThan(100), reason: '$widget has to be there to be cut');
        expect(grows, lessThan(exact * 0.7), reason: '$widget $exact, then $grows');
      }
      expect(count(_exact, 'LineBox: fractional-line-height'), greaterThan(20));
      expect(count(_grows, 'LineBox: fractional-line-height'), 0);
    });
  }, timeout: const Timeout(Duration(minutes: 6)));
}

/// Pages of one thing each.
const _units = <String, String>{
  // Tiles of a fixed height that share a row, with a title that wraps.
  'tiles': r'''
<style>.tiles{display:flex;gap:8px;height:96px}
.tiles>div{flex:1;padding:12px;background:#f5f3ff;display:flex;flex-direction:column;justify-content:flex-end}
.k{font-size:14px}.v{font-size:28px;font-weight:700}</style>
<div class="tiles"><div><div class="k">Monthly report history</div><div class="v">$12,480</div></div>
<div><div class="k">Storage usage alerts</div><div class="v">1,284</div></div>
<div><div class="k">Upgrade plan status</div><div class="v">98.2%</div></div></div>''',
  // Half a phone is too narrow for the button and the badge of each half.
  'half_rows': '''
<style>.halves{display:flex;gap:12px}.half{flex:1;min-width:0;display:flex;gap:8px}.half>div{flex:1}
.half button{padding:8px 16px;border:0;font-size:14px;white-space:nowrap}
.half span{padding:2px 8px;font-size:12px;white-space:nowrap}</style>
<div class="halves"><div class="half"><div>Analytics</div><button>Marketing</button><span>Marketing</span></div>
<div class="half"><div>Analytics</div><button>Marketing</button><span>Marketing</span></div></div>''',
  // The column beside the one that takes the rest is as wide as its content.
  'auto_grid': '''
<style>.halves{display:flex;gap:12px}.halves>div{flex:1}.g{display:grid;grid-template-columns:auto 1fr;gap:8px}
.r{display:flex;gap:6px}.i{width:20px;height:16px;flex-shrink:0;background:#c7d2fe}</style>
<div class="halves"><div class="g"><div class="r"><div class="i"></div><span>Recent international</span></div>
<div class="r"><div class="i"></div><span>Transfer analytics</span></div></div>
<div class="g"><div class="r"><div class="i"></div><span>Recent international</span></div>
<div class="r"><div class="i"></div><span>Transfer analytics</span></div></div></div>''',
  // One item in two columns, stretched in a page with no height.
  'one_item_grid': '''
<div style="display:grid;grid-template-columns:1fr auto;gap:8px"><div style="background:#eef2ff">Transfer analytics</div></div>''',
  // The half that keeps the least width of its content leaves the other less
  // than its share, and less yet with larger text.
  'uneven_halves': '''
<style>.halves{display:flex;gap:12px}.halves>div{flex:1}.halves>div:first-child{min-width:0}
.pair{display:flex;gap:12px;height:112px}.pair>div{flex:1;padding:12px;background:#f5f3ff;display:flex;flex-direction:column}
.k{font-size:13px}.v{font-size:18px;font-weight:700}</style>
<div class="halves"><div><div class="pair"><div style="min-width:0"><div class="k">Storage recent shipping</div><div class="v">98.2%</div></div><div><div class="k">Usage</div><div class="v">1,204,889</div></div></div></div>
<div><div class="pair"><div style="min-width:0"><div class="k">Storage recent shipping</div><div class="v">98.2%</div></div><div><div class="k">Usage</div><div class="v">1,204,889</div></div></div></div></div>''',
  // Columns of no least width in half a phone are narrower than an icon.
  'thin_columns': '''
<style>.halves{display:flex;gap:12px}.halves>div{flex:1}.g{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:16px}
.g>div{padding:8px;background:#fff}.r{display:flex;align-items:center;gap:6px}.i{width:20px;height:20px;background:#c7d2fe}</style>
<div class="halves"><div style="min-width:0"><div class="g"><div><div class="r"><div class="i"></div><span>Shipping confirmed</span></div></div><div>Annual</div><div>Plan</div><div>Team</div></div></div>
<div><div class="g"><div><div class="r"><div class="i"></div><span>Shipping confirmed</span></div></div><div style="white-space:nowrap">International subscription performance</div><div>Plan</div><div>Team</div></div></div></div>''',
  // Columns of 1fr, one of them held open by a long word.
  'pushed_columns': '''
<style>.g{display:grid;grid-template-columns:repeat(3,1fr);gap:8px}.g>div{padding:8px;background:#fff}
.r{display:flex;align-items:center;gap:6px}.i{width:32px;height:32px;background:#c7d2fe}.g>div+div{min-width:0}</style>
<div class="g"><div style="font-size:20px">Internationalization</div><div><div class="r"><div class="i"></div><span>Paid</span></div></div><div><div class="r"><div class="i"></div><span>Sent</span></div></div></div>''',
  // As many columns as fit in a box of a stated width.
  'grid_in_line': '''
<style>.g{display:grid;grid-template-columns:repeat(auto-fill,minmax(200px,1fr));gap:6px}.g>div{padding:12px;border:1px solid #e5e7eb}
.r{display:flex;align-items:center;justify-content:space-between;gap:8px;line-height:20px}.t{padding:2px 8px;font-size:11px;line-height:16px;flex-shrink:0}</style>
<section><div style="width:calc(50% - 8px)"><div class="g"><div><div class="r"><span>Status billing</span><span class="t">Shipping</span></div></div>
<div><div class="r"><span>Status recent</span><span class="t">Annual</span></div></div><div><div class="r"><span>Team</span><span class="t">Delivery</span></div></div></div></div></section>''',
  // A page as high as its window, and a line of what is planned in it.
  'row_in_line': '''
<div style="display:flex;flex-direction:column;min-height:100vh"><header style="height:56px">Plan</header>
<main style="flex:1;width:100%;max-width:900px;margin:0 auto"><div style="display:grid;grid-template-columns:repeat(12,minmax(0,1fr));gap:8px">
<div style="grid-column:span 6;display:flex;align-items:center;gap:10px;min-width:0"><i style="width:20px;height:20px;flex-shrink:0;background:#4f7dff"></i>
<div style="min-width:0"><div style="display:flex;align-items:center;gap:6px"><span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">Incline press, warm-up set</span></div></div></div>
<div style="grid-column:span 6">60 kg</div></div></main></div>''',
  'scroller': '''
<div style="overflow-x:auto"><div style="display:flex;gap:12px;width:max-content">
<span style="white-space:nowrap">Everything you ordered</span><span style="white-space:nowrap">Shipping today</span>
<span style="white-space:nowrap">Waiting for a label</span><span style="white-space:nowrap">Returned last week</span></div></div>''',
  'shares': '''
<div style="display:flex;gap:12px"><div>Orders placed before noon are sent today</div>
<div>Everything else leaves tomorrow morning at the latest</div></div>''',
  // Two phrases with room for both beside a narrow column.
  'named_area': '''
<div style="display:grid;grid-template-columns:60px minmax(0,1fr);grid-template-areas:'side main';column-gap:16px">
<p style="grid-area:side;margin:0">Menu</p><div style="grid-area:main"><div style="display:flex;column-gap:8px">
<span>Fresh every day</span><span>Order before six</span></div></div></div>''',
  // A cell as wide as its words at the least, and in it a word at the far end.
  'auto_margin': '''
<div style="display:grid;grid-template-columns:1fr 2fr;gap:12px"><div><div style="display:flex;align-items:center;gap:6px">
<b>Plan</b><span>Team</span><span style="margin-left:auto">Paid</span></div></div><div>Everything else leaves tomorrow morning at the latest</div></div>''',
  // Screens of a stated height that cut what is past them, and in each a pane
  // of what the bar over it leaves: the last item, the middle one, the first
  // and the only one are pushed by their margins.
  'grown_panes': '''
<style>.s{display:flex;flex-direction:column;height:180px;overflow:hidden;margin-bottom:12px}.s>header{height:48px;flex-shrink:0}
.p{flex:1;display:flex;flex-direction:column;gap:8px;padding:12px}.p>*{margin:0;line-height:20px}.p>b{padding:8px;text-align:center;background:#c7d2fe}</style>
<div class="s"><header>Plan</header><div class="p"><p>Weekly plan</p><p>Four runs, one rest</p><b style="margin-top:auto">Start</b></div></div>
<div class="s"><header>Plan</header><div class="p"><p>Weekly plan</p><p style="margin:auto 0">Four runs, one rest</p><b>Start</b></div></div>
<div class="s"><header>Plan</header><div class="p"><p style="margin-top:auto">Weekly plan</p><p>Four runs, one rest</p><b>Start</b></div></div>
<div class="s" style="height:100px"><header>Plan</header><div class="p"><p style="margin:auto 0">Weekly plan</p></div></div>
<div class="s"><header>Plan</header><div class="p"><p style="margin:auto 0">Weekly plan</p><p>Four runs, one rest</p><b>Start</b></div></div>''',
  'level_cards': '''
<div style="display:flex;gap:12px"><div style="flex:1;display:flex;flex-direction:column"><b>Starter</b><span style="margin-top:auto">Free</span></div>
<div style="flex:1">Everything else leaves tomorrow morning at the latest, and by noon</div></div>''',
  // Two rows, one of them of a height its cards outgrow.
  'grid_rows': '''
<style>.g{display:grid;grid-template-columns:1fr 1fr;grid-template-rows:110px auto;gap:12px}.g>div{padding:12px;background:#eef2ff}
.g h3{margin:0 0 6px;font-size:16px}.g p{margin:0}</style>
<div class="g"><div><h3>Fieldwork notes</h3><p>Quiet hours and late trains across the northern line</p></div>
<div><h3>Reading list</h3><p>Four short books for a long week</p></div><div style="grid-column:1/3">Updated on Monday</div></div>''',
  'fraction': '''
<p style="font-size:15px;line-height:1.5;margin:0">Every order ships from the closest store, so most of them arrive on the day they are placed.</p>''',
  'broken_words': '''
<p style="margin:0;width:180px;word-break:break-all">Transaction 8f14e45fceea167a5a36dedd4bea2543 confirmed</p>''',
  'full_max': '''
<div style="display:flex"><div style="height:44px;padding:0 20px;display:flex;align-items:center;justify-content:center;flex-shrink:0;background:#4f7dff">
<div style="flex-shrink:0;max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">Track</div></div></div>''',
  'ratio': '''
<style>.days{display:grid;grid-template-columns:repeat(4,1fr);gap:4px}
.days>div{aspect-ratio:1;display:flex;align-items:center;justify-content:center;background:#eef2ff}</style>
<div class="days"><div>1</div><div>2</div><div>3</div><div>4</div><div>5</div><div>6</div><div>7</div><div>8</div></div>''',
  'ratio_text': '''
<div style="aspect-ratio:4;padding:12px;background:#eef2ff">Every order ships from the closest store, so most of them arrive on the day they are placed. Late ones are free, and returns are too.</div>''',
  'one_line': r'''
<style>.c{display:flex;gap:12px;align-items:flex-start}.c>div{flex:1;padding:16px;border:1px solid #e5e7eb}
@media (max-width:900px){.c{flex-direction:column}}</style>
<div class="c"><div><div>Starter</div><div>$12</div></div><div><div>Team</div><div>$49</div></div><div><div>Scale</div><div>$99</div></div></div>''',
  // Cards that a column at some widths is too narrow for on one line.
  'wrapping_cards': '''
<style>.c{display:flex;gap:12px;align-items:center}.c>div{flex:1;padding:16px;border:1px solid #e5e7eb;display:flex;flex-direction:column;gap:8px}
.t{padding:8px;background:#4f46e5;color:#fff;white-space:nowrap}@media (max-width:640px){.c{flex-direction:column}}</style>
<div class="c"><div><div>Every order ships from the closest store on the day it is placed</div><div class="t">Read about our orders</div></div><div><div>Late ones are free, and returns are free for a month after that</div><div class="t">Read about our returns</div></div><div><div>Points are added on the first day of the month, for a year or so</div><div class="t">Read about our points</div></div></div>''',
  'wrapping_stack': '''
<style>.hero{display:flex;flex-direction:column;align-items:center;gap:18.4px;max-width:740px;margin:0 auto;text-align:center}
.hero h1{margin:0;font-size:36px;line-height:42px}.pill{display:inline-flex;align-items:center;gap:8px;padding:6px 15px;border:1px solid #c7d2fe}</style>
<div class="hero"><div class="pill"><span>Winter archive</span><b>New flagship store in the old harbour of the city</b></div>
<h1>Precision sound and modular bags for every calm evening walk home</h1></div>''',
  'shrunk_cell': '''
<div style="display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px"><div style="max-width:740px;margin:0 auto;display:flex;flex-direction:column;align-items:flex-start;gap:12px"><div>Quiet hours across the <span style="display:inline-block;padding:2px 8px;background:#dcfce7">northern line of the city</span> and late trains to the shore</div><b>Open</b></div>
<div style="max-width:740px;margin:0 auto;display:flex;flex-direction:column;align-items:flex-start;gap:12px"><div>Weekly digest of the <span style="display:inline-block;padding:2px 8px;background:#dcfce7">shared budget of the house</span> on the first day of the month</div><b>Plan</b></div></div>''',
  // The cap on the text is not told to an IntrinsicHeight.
  'centred_column': '''
<div style="display:flex;gap:16px"><div style="flex:1"><div style="max-width:740px;margin:0 auto;display:flex;flex-direction:column;align-items:flex-end;gap:8px"><p style="margin:0;max-width:300px">Every order ships from the closest store on the day it is placed</p><b>Open</b></div></div>
<div style="flex:1"><div style="max-width:740px;margin:0 auto">Weekly digest</div></div></div>''',
  // A row that may be less than what is in it, and one that may not.
  'zero_row': '''
<div style="position:relative;height:120px"><div style="position:absolute;inset:0;display:grid;grid-template-columns:1fr 1fr;grid-template-rows:minmax(0,1fr);gap:8px"><div style="padding:12px;background:#eef2ff">Quiet hours and late trains across the northern line, and more to come</div><div style="padding:12px;background:#eef2ff;display:flex;flex-direction:column"><b>Plan</b><span>Weekly</span><span style="margin-top:auto">Open</span></div></div></div>''',
  'share_row': '''
<div style="position:relative;height:120px"><div style="position:absolute;inset:0;display:grid;grid-template-columns:1fr 1fr;grid-template-rows:1fr;gap:8px"><div style="padding:12px;background:#eef2ff">Quiet hours and late trains across the northern line, and more to come</div><div style="padding:12px;background:#eef2ff;display:flex;flex-direction:column"><b>Plan</b><span>Weekly</span><span style="margin-top:auto">Open</span></div></div></div>''',
  'stated_column': '''
<div style="display:grid;grid-template-columns:40px 1fr auto;gap:12px"><span>Performance</span><span>Billing</span><span>Open</span><span>Plan</span><span>Weekly</span><span>Open</span></div>''',
  'inline_pill': '''
<p style="margin:0">Every <mark style="padding:0 4px;border-radius:3px;background:#fef3c7">container</mark> is checked before it leaves the port</p>''',
};

/// Boxes of a fixed height, each round cards that outgrow what the boxes
/// between them leave of it.
final Map<String, String> _held = () {
  const title = '<b style="font-size:16px">Fieldwork notes</b>', copy = 'Quiet hours and late trains across the northern line';
  const look = 'padding:12px;background:#eef2ff';
  const cards = [
    '<div style="display:flex;flex-direction:column;gap:6px;$look">$title<span>$copy</span></div>',
    '<div style="$look"><h3 style="margin:0 0 6px;font-size:16px">Fieldwork notes</h3><p style="margin:0">$copy</p></div>',
    '<div style="display:flex;flex-direction:column;gap:6px;height:84px;$look">$title<span>$copy</span></div>',
    '<div style="display:flex;gap:10px;$look"><i style="width:24px;height:24px;flex:none;background:#c7d2fe"></i><div>$title<p style="margin:0">$copy</p></div></div>',
    '<div style="display:flex;flex-direction:column;gap:6px;$look">$title<span style="margin-top:auto">$copy</span></div>',
  ];
  const side = '<div style="width:60px">x</div>';
  final boxes = <String, String Function(String card)>{
    'cell': (card) => '<div style="display:flex;height:110px"><div style="flex:1;padding:10px">$card</div>$side</div>',
    'column_in_cell': (card) =>
        '<div style="display:flex;height:110px"><div style="flex:1;display:flex;flex-direction:column;justify-content:center;padding:6px"><div>$card</div></div>$side</div>',
    'aligned_apart': (card) =>
        '<div style="display:flex;height:110px"><div style="flex:1;display:flex;padding:6px"><div style="align-self:center;flex:1">$card</div>$side</div>$side</div>',
    'grid_cell': (card) =>
        '<div style="display:grid;grid-template-columns:1fr 1fr;grid-template-rows:110px"><div style="padding:10px">$card</div>$side</div>',
    'auto_rows': (card) => '<div style="display:grid;grid-template-columns:1fr 1fr;grid-auto-rows:110px;gap:12px">$card$card$card</div>',
    'insets': (card) =>
        '<div style="position:relative;height:110px"><div style="position:absolute;top:0;bottom:0;left:0;width:200px;padding:10px">$card</div></div>',
    'share': (card) =>
        '<div style="position:relative;height:110px"><div style="position:absolute;left:0;right:0;bottom:0;height:60%;display:flex;align-items:center;gap:8px"><div style="flex:1">$card</div><span>x</span></div></div>',
    'greatest': (card) => '<div style="max-height:110px;padding:10px"><b>Head</b>$card</div>',
    'rest_of_column': (card) =>
        '<div style="display:flex;flex-direction:column;height:140px"><b>Head</b><div style="flex:1;min-height:0;padding:10px">$card</div></div>',
    'from_nothing': (card) =>
        '<div style="display:flex;flex-direction:column;gap:12px"><div style="flex:0.4 1 0;min-height:80px;padding:10px">$card</div>$side</div>',
    // Beside what is a share of the height, so that no one knows what is left.
    'beside_a_share': (card) =>
        '<div style="display:flex;flex-direction:column;height:180px"><div style="height:20%;flex-shrink:0"></div><div style="flex:1;min-height:0;display:grid;grid-template-columns:1fr 1fr;grid-template-rows:minmax(0,1fr)">$card$side</div></div>',
    'gives_way': (card) =>
        '<div style="display:flex;flex-direction:column;max-height:110px"><div style="flex:1;min-height:0;display:flex"><div style="flex:1;display:flex">$card</div>$side</div></div>',
    // A screen that cuts a pane which parts its own height.
    'cut': (card) =>
        '<div style="display:flex;flex-direction:column;height:130px;overflow:hidden"><b>Head</b><div style="flex:1;display:flex;flex-direction:column"><b>Plan</b><div style="flex:1;min-height:0;display:flex">$card$side</div></div></div>',
    'ratio': (card) =>
        '<div style="position:relative;width:260px;aspect-ratio:2"><div style="width:100%;height:100%;background:#c7d2fe"></div><div style="position:absolute;inset:0;padding:10px">$card</div></div>',
  };
  return {
    for (final MapEntry(key: id, value: box) in boxes.entries)
      'held_$id': '<div style="display:flex;flex-direction:column;gap:120px">${[for (final card in cards) '<section>${box(card)}</section>'].join()}</div>',
  };
}();

/// [count] pages of sections as apps have them, in slots of many widths.
List<String> _battery({required int seed, required int count}) {
  final rng = Random(seed);
  T pick<T>(List<T> of) => of[rng.nextInt(of.length)];
  bool chance(double p) => rng.nextDouble() < p;
  String some(int n, String Function(int) of) => [for (var i = 0; i < n; i++) of(i)].join();
  const lexicon = [
    'monthly', 'report', 'history', 'storage', 'usage', 'alerts', 'upgrade', 'plan', 'status', 'invite', 'team', //
    'members', 'recent', 'activity', 'shipping', 'delivery', 'confirmed', 'customer', 'annual', 'billing', 'transfer',
    'pending', 'review', 'available', 'notifications', 'marketing', 'international', 'subscription', 'performance',
  ];
  String words(int n) {
    final s = [for (var i = 0; i < n; i++) pick(lexicon)].join(' ');
    return s[0].toUpperCase() + s.substring(1);
  }

  String figure() => pick(const [r'$12,480', '1,284', '98.2%', r'$249,310.75', '3m 42s', '+4.2%', '1,204,889']);
  String size() => 'font-size:${pick(const [12, 13, 14, 15, 16])}px';
  String keep(double p) => chance(p) ? 'white-space:nowrap;' : '';
  String gap() => 'gap:${pick(const [6, 8, 12, 16])}px';
  String icon() {
    final side = pick(const [16, 20, 24, 32]);
    return '<span style="display:block;width:${side}px;height:${side}px;background:#c7d2fe;${chance(.7) ? 'flex-shrink:0' : ''}"></span>';
  }

  String badge() =>
      '<span style="padding:2px 8px;background:#eef2ff;font-size:11px;${keep(.6)}${chance(.5) ? 'flex-shrink:0' : ''}">${words(1)}</span>';
  String button() =>
      '<button style="padding:8px 12px;border:0;${size()};${keep(.6)}${chance(.4) ? 'flex-shrink:0' : ''}">${words(pick(const [1, 2]))}</button>';
  String label(int most) => '<span style="${size()};${keep(.3)}">${words(1 + rng.nextInt(most))}</span>';

  // A row of tiles of one height, a title over a figure in each.
  String tiles() =>
      '<div style="display:flex;${gap()};height:${pick(const [80, 96, 112, 128])}px">${some(pick(const [2, 3, 4]), (_) => '''
<div style="${pick(const ['flex:1', 'flex:1 1 auto', 'flex:1;min-width:0'])};padding:12px;background:#f5f3ff;display:flex;flex-direction:column;justify-content:${pick(const ['space-between', 'center', 'flex-end'])}">
<div style="${size()}">${words(pick(const [1, 2, 3]))}</div><div style="font-size:${pick(const [18, 22, 28])}px;font-weight:700">${figure()}</div></div>''')}</div>';
  // Narrow cards, three or so to a line.
  String cards() =>
      '<div style="display:grid;grid-template-columns:repeat(${pick(const [2, 3, 4])},${pick(const ['1fr', 'minmax(0,1fr)'])});${gap()}">${some(pick(const [3, 4, 6]), (_) => '''
<div style="padding:8px;background:#fff;display:flex;flex-direction:column;gap:6px;${chance(.3) ? 'height:110px' : ''}">
<div style="display:flex;align-items:center;gap:6px">${icon()}${label(2)}${chance(.4) ? badge() : ''}</div>
<div style="font-size:20px;font-weight:700">${figure()}</div>${chance(.4) ? '<div style="display:flex;gap:6px">${button()}${button()}</div>' : ''}</div>''')}</div>';
  // As many cards to a line as there is room for.
  String fitted() =>
      '<div style="display:grid;grid-template-columns:repeat(${pick(const ['auto-fit', 'auto-fill'])},minmax(${pick(const ['120px', '200px', '280px'])},1fr));${gap()}">${some(pick(const [2, 3, 5]), (_) => '''
<div style="padding:12px;border:1px solid #e5e7eb;${chance(.35) ? 'height:96px;' : ''}${chance(.5) ? 'display:flex;flex-direction:column;justify-content:space-between' : ''}">
<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;${size()}"><span>${words(pick(const [1, 2]))}</span>${badge()}</div>
<div style="font-size:24px;font-weight:700">${figure()}</div></div>''')}</div>';
  // Columns as wide as their text, in a face whose widths go by its weight.
  String table() {
    final kept = [for (var i = 0, n = pick(const [2, 3, 4]); i < n; i++) chance(.4)];
    String row(String tag, String Function() of) =>
        '<tr>${some(kept.length, (i) => '<$tag style="padding:8px;text-align:left;font-size:13px;${tag == 'th' ? 'font-weight:700;' : ''}${kept[i] ? 'white-space:nowrap' : ''}">${of()}</$tag>')}</tr>';
    final body = some(3, (_) => row('td', () => chance(.6) ? words(pick(const [1, 2, 3])) : chance(.5) ? figure() : badge()));
    final drawn = '<table style="width:100%;border-collapse:collapse;font-family:Graded">${row('th', () => words(1))}$body</table>';
    return chance(.5) ? '<div style="overflow-x:auto">$drawn</div>' : drawn;
  }

  // A table of set columns with a line across all of them.
  String banner() {
    final n = pick(const [2, 3, 4]);
    String row() => '<tr>${some(n, (_) => '<td style="padding:8px;${size()}">${words(pick(const [1, 2]))}</td>')}</tr>';
    return '<table style="width:100%;table-layout:fixed;border-collapse:collapse">${row()}<tr><td colspan="$n" style="padding:8px;background:#f3f4f6">'
        '<div style="display:flex;justify-content:space-between;gap:12px">${label(2)}${label(2)}</div></td></tr>${row()}</table>';
  }

  // What goes to the next line where this one is full.
  String wrapped() =>
      '<div style="display:flex;flex-wrap:wrap;align-items:center;${gap()}">${some(pick(const [3, 5, 7]), (_) => pick([button, badge, () => '<div style="display:flex;gap:6px;align-items:center">${icon()}${label(3)}</div>', () => '<div style="flex:1 1 ${pick(const [120, 160, 200])}px;padding:8px;background:#eef2ff"><div style="display:flex;justify-content:space-between;gap:8px">${label(2)}<span style="${keep(.6)}">${figure()}</span></div></div>'])())}</div>';
  // A grid of a stated height.
  String fixed() =>
      '<div style="display:grid;grid-template-columns:${pick(const ['1fr', 'repeat(2,1fr)', 'repeat(3,1fr)', '1fr auto'])};height:${pick(const [56, 96, 140])}px;${gap()}">${some(pick(const [1, 2, 3]), (_) => '<div style="padding:8px;background:#eef2ff">${label(3)}</div>')}</div>';
  // A bar with something at each end.
  String bar() =>
      '<div style="display:flex;align-items:center;${gap()};${chance(.3) ? 'height:48px' : ''}">${some(pick(const [1, 2]), (_) => pick([icon, badge, () => label(2)])())}<div style="margin-left:auto;display:flex;gap:8px;align-items:center">${some(pick(const [1, 2, 3]), (_) => pick([icon, badge, button])())}</div></div>';
  // A picture beside a text that takes the rest.
  String media() =>
      '<div style="display:flex;${gap()};padding:8px;background:#fff"><div style="width:${pick(const [48, 72])}px;background:#fde68a;${chance(.6) ? 'flex-shrink:0' : ''}"></div>'
      '<div style="${pick(const ['flex:1', 'flex:1;min-width:0', 'flex:1 1 auto', ''])};display:flex;flex-direction:column;gap:4px">${label(3)}${label(5)}'
      '<div style="display:flex;gap:8px;align-items:center">${badge()}<span style="margin-left:auto">${figure()}</span></div></div>${chance(.4) ? button() : ''}</div>';
  // Two columns, one as wide as its content.
  String beside() =>
      '<div style="display:grid;grid-template-columns:${pick(const ['1fr auto', 'auto 1fr', 'auto 1fr auto', '40px 1fr auto'])};${gap()}">${some(pick(const [2, 3, 4]), (_) => pick([badge, button, () => label(3), () => '<div style="display:flex;gap:6px">${icon()}${label(2)}</div>'])())}</div>';

  String slot(String of) => pick([
    of,
    of,
    '<div style="padding:16px">$of</div>',
    '<div style="display:flex;gap:12px"><div style="flex:1 1 auto">$of</div>${icon()}</div>',
    '<div style="display:flex;gap:12px"><div style="flex:1;min-width:0">$of</div><div style="flex:1">$of</div></div>',
    '<div style="width:${pick(const ['45%', '80%', 'calc(50% - 8px)'])}">$of</div>',
    '<div style="max-width:${pick(const ['60%', '240px', '360px'])}">$of</div>',
  ]);

  final kinds = [tiles, cards, fitted, table, banner, wrapped, fixed, bar, media, beside];
  return [
    for (var i = 0; i < count; i++)
      '<div style="display:flex;flex-direction:column;gap:20px;line-height:${pick(const ['1.5', '1.4', '20px'])}">'
          '${some(6, (at) => '<section>${slot(kinds[(i + at) % kinds.length]())}</section>')}</div>',
  ];
}

/// Writes the faces the pages name into [dir]: Roboto as Flutter has it, regular
/// and bold, and one that goes from the one weight to the other.
Future<void> _writeFonts(String dir) async {
  final said = await Process.run(_flutter, ['--version', '--machine']);
  final text = '${said.stdout}';
  final sdk = jsonDecode(text.substring(text.indexOf('{'))) as Map<String, dynamic>;
  final from = '${sdk['flutterRoot']}/bin/cache/artifacts/material_fonts';
  if (!File('$from/Roboto-Regular.ttf').existsSync()) await Process.run(_flutter, ['precache', '--universal']);
  Directory(dir).createSync(recursive: true);
  final regular = File('$from/Roboto-Regular.ttf').readAsBytesSync();
  File('$dir/Roboto-Regular.ttf').writeAsBytesSync(regular);
  File('$dir/Roboto-Bold.ttf').writeAsBytesSync(File('$from/Roboto-Bold.ttf').readAsBytesSync());
  File('$dir/Graded.ttf').writeAsBytesSync(_withWeights(regular));
}

/// [font] with a weight axis from 400 to 700, along which every glyph gets
/// wider by a thirtieth of an em (OpenType fvar and HVAR).
Uint8List _withWeights(Uint8List font) {
  final from = ByteData.sublistView(font);
  final tables = <String, Uint8List>{
    for (var at = 12; at < 12 + 16 * from.getUint16(4); at += 16)
      String.fromCharCodes(font, at, at + 4): Uint8List.sublistView(
        font,
        from.getUint32(at + 8),
        from.getUint32(at + 8) + from.getUint32(at + 12),
      ),
  };
  final em = ByteData.sublistView(tables['head']!).getUint16(18);
  tables['fvar'] = Uint8List.sublistView(
    ByteData(36)
      ..setUint32(0, 0x00010000)
      ..setUint16(4, 16)
      ..setUint16(6, 2)
      ..setUint16(8, 1)
      ..setUint16(10, 20)
      ..setUint16(14, 8)
      ..setUint32(16, 0x77676874) // wght
      ..setInt32(20, 400 << 16)
      ..setInt32(24, 400 << 16)
      ..setInt32(28, 700 << 16)
      ..setUint16(34, 256),
  );
  tables['HVAR'] = Uint8List.sublistView(
    ByteData(64)
      ..setUint32(0, 0x00010000)
      ..setUint32(4, 20) // the store
      ..setUint32(8, 58) // which delta each glyph has: all the one
      // Item variation store: one region, one table of one delta.
      ..setUint16(20, 1)
      ..setUint32(22, 12)
      ..setUint16(26, 1)
      ..setUint32(28, 22)
      ..setUint16(32, 1)
      ..setUint16(34, 1)
      ..setInt16(36, 0)
      ..setInt16(38, 0x4000)
      ..setInt16(40, 0x4000)
      ..setUint16(42, 1)
      ..setUint16(44, 1)
      ..setUint16(46, 1)
      ..setUint16(48, 0)
      ..setInt16(50, em ~/ 30)
      // Delta set index map.
      ..setUint8(58, 0)
      ..setUint8(59, 0)
      ..setUint16(60, 1)
      ..setUint8(62, 0),
  );
  final names = tables.keys.toList()..sort();
  final directory = ByteData(12 + 16 * names.length)
    ..setUint32(0, from.getUint32(0))
    ..setUint16(4, names.length);
  final body = BytesBuilder();
  for (final (i, name) in names.indexed) {
    final table = tables[name]!;
    for (var k = 0; k < 4; k++) {
      directory.setUint8(12 + 16 * i + k, name.codeUnitAt(k));
    }
    directory
      ..setUint32(20 + 16 * i, directory.lengthInBytes + body.length)
      ..setUint32(24 + 16 * i, table.length);
    body
      ..add(table)
      ..add(Uint8List(-table.length % 4));
  }
  return Uint8List.fromList([...directory.buffer.asUint8List(), ...body.takeBytes()]);
}

/// The pages of [html], by id, as reader/ reads them from `site/` in [tmp].
Future<Map<String, Page>> _read(Map<String, String> html, Directory tmp) async {
  final site = Directory('${tmp.path}/site');
  for (final MapEntry(key: id, value: body) in html.entries) {
    File('${site.path}/$id.html').writeAsStringSync('''
<!doctype html><html lang="en"><head><meta charset="utf-8"><title>$id</title><style>
@font-face{font-family:Roboto;font-weight:400;src:url(fonts/Roboto-Regular.ttf)}
@font-face{font-family:Roboto;font-weight:700;src:url(fonts/Roboto-Bold.ttf)}
@font-face{font-family:Graded;font-weight:400 700;src:url(fonts/Graded.ttf)}
*{box-sizing:border-box}body{margin:0;font:14px/20px Roboto;color:#111827}main{padding:16px}button{font-family:inherit}
</style></head><body><main>$body</main></body></html>
''');
  }
  final list = File('${tmp.path}/pages.tsv')
    ..writeAsStringSync([for (final id in html.keys) '$id\t${site.path}/$id.html'].join('\n'));
  final read = await Process.run(
    'bun',
    ['src/cli.ts', '--pages', list.path, '-o', '${tmp.path}/ir', '--viewport', '390x844', '--widths', _widths.join(',')],
    workingDirectory: '${Directory.current.parent.path}/reader',
  );
  expect(read.exitCode, 0, reason: '${read.stdout}\n${read.stderr}');
  return {for (final id in html.keys) id: Page.read('${tmp.path}/ir/$id/page.json')};
}

/// Lays [pages] out under [policy] in the package [dir], and tells what did
/// not fit, of them and of two boxes that cannot hold what is in them, and how
/// many of each css_box widget there are, and why.
Future<({Map<String, int> cssBox, List<dynamic> found, int renders})> _draw(List<Page> pages, LayoutPolicy policy, String dir) async {
  final name = dir.split('/').last;
  final built = LayoutPolicyConfig.run(
    policy,
    () => writePackage(pages, dir, name: name, options: const Options(plain: true, verifyIr: true)),
  );
  // Of the pages made at random: each of the others is there for one widget.
  final cssBox = <String, int>{};
  for (final e in built.emitted.emitters) {
    if (!e.page.id.startsWith('battery_')) continue;
    e.stats.cssBox.forEach((key, n) => cssBox.update(key, (was) => was + n, ifAbsent: () => n));
  }
  File('$dir/test/wave23b_test.dart')
    ..createSync(recursive: true)
    ..writeAsStringSync('''
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$name/$name.dart';

void main() {
  final screens = <String, Widget Function()>{
    'control row': () => const Row(children: [SizedBox(width: 2000, height: 10)]),
    'control column': () => const Align(
      alignment: Alignment.topLeft,
      child: SizedBox(height: 20, child: Column(children: [SizedBox(width: 10, height: 40)])),
    ),
${[for (final e in built.emitted.emitters) "    '${e.page.id}': () => const ${e.screenClass}(),"].join('\n')}
  };
  testWidgets('every width and text size', (tester) async {
    await tester.runAsync(() async {
      final faces = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final face in faces.cast<Map<String, dynamic>>()) {
        final family = face['family'] as String;
        for (final name in {family, family.split('/').last, 'packages/$name/\$family'}) {
          final loader = FontLoader(name);
          for (final font in (face['fonts'] as List).cast<Map<String, dynamic>>()) {
            loader.addFont(rootBundle.load(font['asset'] as String));
          }
          await loader.load();
        }
      }
    });
    final found = <Object>[];
    var at = <String, Object>{};
    var renders = 0;
    final was = FlutterError.onError;
    FlutterError.onError = (d) => found.add({...at, 'message': d.exceptionAsString().split('\\n').first});
    tester.view.devicePixelRatio = 1;
    for (final MapEntry(key: page, value: build) in screens.entries) {
      for (final width in const $_widths) {
        for (final scale in const $_scales) {
          at = {'page': page, 'width': width, 'scale': scale};
          tester.view.physicalSize = Size(width.toDouble(), 900);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(
            WidgetsApp(
              color: const Color(0xFFFFFFFF),
              builder: (context, _) => MediaQuery(
                data: MediaQueryData(size: Size(width.toDouble(), 900), textScaler: TextScaler.linear(scale)),
                child: build(),
              ),
            ),
          );
          if (tester.takeException() case final thrown?) found.add({...at, 'message': 'threw \$thrown'});
          renders++;
        }
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    FlutterError.onError = was;
    tester.view.reset();
    File('found.json').writeAsStringSync(jsonEncode({'found': found, 'renders': renders}));
  });
}
''');
  var got = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: dir);
  if (got.exitCode != 0) got = await Process.run(_flutter, ['pub', 'get'], workingDirectory: dir);
  expect(got.exitCode, 0, reason: '${got.stdout}\n${got.stderr}');
  final run = await Process.run(_flutter, ['test', '--no-pub', 'test/wave23b_test.dart'], workingDirectory: dir);
  expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
  final told = jsonDecode(File('$dir/found.json').readAsStringSync()) as Map<String, dynamic>;
  return (cssBox: cssBox, found: told['found'] as List, renders: told['renders'] as int);
}
