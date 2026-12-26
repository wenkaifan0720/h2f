/// Regression tests for wave 26C: what `visibility: hidden` leaves out of a page.
///
/// It takes its room as before, paints nothing and takes no tap, and what is
/// visible in it shows all the same (CSS 2.1 11.2).
library;

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

import 'wave26c_support.dart';

const _dark = '@media (prefers-color-scheme: dark)';
const _below = '<div style="height:20px;background:#820000"></div>';

/// Boxes that are hidden, 40px high and over 100px wide, each over [_below].
final _hidden = {
  'a box': '<div style="visibility:hidden;height:40px;background:#810000"></div>$_below',
  'words': '<p style="visibility:hidden;font-size:40px;line-height:40px">MMMM</p>$_below',
  'a word among others':
      '<p style="font-size:40px;line-height:40px"><span style="visibility:hidden">MMM</span> M</p>$_below',
  'a button':
      '<button style="visibility:hidden;display:block;width:120px;height:40px;background:#810000">Go</button>$_below',
  'a picture':
      '<svg style="visibility:hidden;display:block" width="120" height="40"><rect width="120" height="40"></rect></svg>'
      '$_below',
  'a row of a table':
      '<table style="border-collapse:collapse;width:100%"><tr style="visibility:hidden;background:#810000">'
      '<td style="height:40px;padding:0"></td></tr></table>$_below',
  'one that is clear too': '<div style="visibility:hidden;opacity:0;height:40px;background:#810000"></div>$_below',
};

const _shown = 'x{display:block;height:40px;background:#810000';

void main() {
  test('it is not wrapped again where nothing shows of it', () {
    final clear = withPages({'clear': htmlPage(_hidden['one that is clear too']!)}, codeOf);
    expect(clear, isNot(contains('Visibility(')));
    final plain = withPages({'plain': htmlPage('<p>One</p><p>Two</p>')}, codeOf);
    expect(plain, isNot(contains('Visibility(')));
  });

  test('it keeps its room and its state', () {
    final box = withPages({'box': htmlPage(_hidden['a box']!)}, codeOf);
    expect(
      box,
      contains('Visibility( visible: false, maintainState: true, maintainAnimation: true, maintainSize: true,'),
    );
  });

  test('800 rows, each with a hidden mark, are written in no more than a few seconds', () {
    final rows = [
      for (var i = 0; i < 800; i++) '<div class="row"><i class="${i.isEven ? 'off' : 'on'}"></i>Row $i</div>',
    ];
    withPages(
      {
        'rows': htmlPage(
          '<div>${rows.join()}</div>',
          css:
              '.row{padding:8px}i{display:inline-block;width:8px;height:8px;background:#810000}.off{visibility:hidden}',
        ),
      },
      (pages) {
        final watch = Stopwatch()..start();
        final emitter = Emitter(pages.single, Tokens(), options: const Options())..lower();
        final code = emitter.render();
        expect(code, allOf(contains('Row 0'), contains('Row 799'), contains('visible: false')));
        expect(watch.elapsedMilliseconds, lessThan(12000));
      },
    );
  });

  for (final policy in LayoutPolicy.values) {
    group(policy.name, () {
      late final Map<String, Drawn> drawn;
      final names = {for (final (i, name) in _hidden.keys.indexed) name: 'hidden_$i'};
      setUpAll(
        () => drawn = withPages(
          {
            for (final MapEntry(:key, :value) in _hidden.entries) names[key]!: htmlPage(value),
            'shown_in_hidden': htmlPage(
              '<div style="visibility:hidden;height:40px;background:#810000">'
              '<div style="visibility:visible;width:60px;height:40px;background:#830000"></div></div>$_below',
            ),
            'by_scheme': htmlPage('<x></x>$_below', css: '$_shown;visibility:hidden}$_dark{x{visibility:visible}}'),
            'by_width': htmlPage(
              '<x></x>$_below',
              css: '$_shown;visibility:hidden}@media (min-width:600px){x{visibility:visible}}',
            ),
          },
          (pages) =>
              drawPages(pages, policy: policy, widths: [390, 820], dark: true, points: [(20, 20), (100, 20), (20, 50)]),
        ),
      );
      List<String> at(String shot) {
        expect(drawn[shot]!.errors, isEmpty);
        return [...drawn[shot]!.colors.values];
      }

      const none = 'ffffffff', red = '810000ff', below = '820000ff';
      for (final name in _hidden.keys) {
        test('$name leaves its room', () => expect(at('${names[name]} 390'), [none, none, below]));
      }

      test('what is visible in it shows', () => expect(at('shown_in_hidden 390'), ['830000ff', none, below]));

      test('it is hidden in one scheme', () {
        expect(at('by_scheme 390'), [none, none, below]);
        expect(at('by_scheme 390 dark'), [red, red, below]);
      });

      test('it is hidden up to a width', () {
        expect(at('by_width 390'), [none, none, below]);
        expect(at('by_width 820'), [red, red, below]);
      });
    });
  }
}
