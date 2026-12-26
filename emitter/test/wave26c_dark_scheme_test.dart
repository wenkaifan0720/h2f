/// Regression tests for wave 26C: a page in the light scheme and in the dark one.
///
/// The colours are those Chrome paints, near the top of the page and under it,
/// where only the canvas is (css-backgrounds-3 2.11.2).
library;

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

import 'wave26c_support.dart';

const _dark = '@media (prefers-color-scheme: dark)', _light = '@media (prefers-color-scheme: light)';

typedef _Case = ({String page, (String, String) light, (String, String) dark});

final _pages = <String, _Case>{
  // The dark rule is for the dark scheme alone.
  'light_default': (
    page: htmlPage('', css: 'body{background:#fafafa}$_dark{body{background:#101418}}'),
    light: ('fafafa', 'fafafa'),
    dark: ('101418', '101418'),
  ),
  'only_a_dark_rule': (
    page: htmlPage('', css: '$_dark{body{background:#101418}}'),
    light: ('ffffff', 'ffffff'),
    dark: ('101418', '101418'),
  ),
  // Dark in both, as it has no rule for either.
  'dark_default': (
    page: htmlPage('', css: 'body{background:#101418}'),
    light: ('101418', '101418'),
    dark: ('101418', '101418'),
  ),
  'dark_default_light_rule': (
    page: htmlPage('', css: 'body{background:#101418}$_light{body{background:#fafafa}}'),
    light: ('fafafa', 'fafafa'),
    dark: ('101418', '101418'),
  ),
  'light_dark_function': (
    page: htmlPage('', css: ':root{color-scheme:light dark}body{background:light-dark(#fafafa,#101418)}'),
    light: ('fafafa', 'fafafa'),
    dark: ('101418', '101418'),
  ),
  // A class or an attribute of the page is not the scheme of the window.
  'class_dark': (
    page: htmlPage('', css: 'body{background:#fafafa}.dark body{background:#101418}', html: 'class="dark"'),
    light: ('101418', '101418'),
    dark: ('101418', '101418'),
  ),
  'class_not_dark': (
    page: htmlPage('', css: 'body{background:#fafafa}.dark body{background:#101418}'),
    light: ('fafafa', 'fafafa'),
    dark: ('fafafa', 'fafafa'),
  ),
  'data_theme': (
    page: htmlPage(
      '',
      css: 'body{background:#fafafa}[data-theme="dark"] body{background:#101418}',
      html: 'data-theme="dark"',
    ),
    light: ('101418', '101418'),
    dark: ('101418', '101418'),
  ),
  // The window is white where the page has no background, or as dark as
  // Chrome makes it where the root is of the dark scheme.
  'no_background': (page: htmlPage(''), light: ('ffffff', 'ffffff'), dark: ('ffffff', 'ffffff')),
  'dark_scheme': (
    page: htmlPage('', css: ':root{color-scheme:dark}'),
    light: ('121212', '121212'),
    dark: ('121212', '121212'),
  ),
  'both_schemes': (
    page: htmlPage('', css: ':root{color-scheme:light dark}'),
    light: ('ffffff', 'ffffff'),
    dark: ('121212', '121212'),
  ),
  'both_schemes_words': (
    page: htmlPage(
      '<main style="height:100px;background:#fafafa"><p>Words</p><button>Go</button></main>',
      css: ':root{color-scheme:light dark}',
    ),
    light: ('fafafa', 'ffffff'),
    dark: ('fafafa', '121212'),
  ),
  'only_light': (
    page: htmlPage('', css: ':root{color-scheme:only light}'),
    light: ('ffffff', 'ffffff'),
    dark: ('ffffff', 'ffffff'),
  ),
  'scheme_by_rule_card': (
    page: htmlPage(
      '<main style="height:100px;background:#fafafa"></main>',
      css: ':root{color-scheme:light}$_dark{:root{color-scheme:dark}}',
    ),
    light: ('fafafa', 'ffffff'),
    dark: ('fafafa', '121212'),
  ),
  // It shows through a background that lets it.
  'see_through_body': (
    page: htmlPage('', css: 'body{background:rgba(0,0,0,.5)}'),
    light: ('7f7f7f', '7f7f7f'),
    dark: ('7f7f7f', '7f7f7f'),
  ),
  'see_through_root': (
    page: htmlPage('', css: 'html{background:rgba(0,0,0,.5)}'),
    light: ('7f7f7f', '7f7f7f'),
    dark: ('7f7f7f', '7f7f7f'),
  ),
  'dark_scheme_see_through': (
    page: htmlPage('', css: ':root{color-scheme:dark}body{background:rgba(255,255,255,.5)}'),
    light: ('898989', '898989'),
    dark: ('898989', '898989'),
  ),
  'see_through_dark_rule': (
    page: htmlPage('', css: 'body{background:#fafafa}$_dark{body{background:rgba(255,0,0,.5)}}'),
    light: ('fafafa', 'fafafa'),
    dark: ('ff7f7f', 'ff7f7f'),
  ),
  // The root's filter takes in the canvas, not the window under it, and the
  // body's filter neither.
  'root_filter': (
    page: htmlPage('', css: 'html{filter:invert(1)}'),
    light: ('ffffff', 'ffffff'),
    dark: ('ffffff', 'ffffff'),
  ),
  'root_filter_solid': (
    page: htmlPage('', css: 'html{filter:invert(1);background:#fafafa}'),
    light: ('050505', '050505'),
    dark: ('050505', '050505'),
  ),
  'root_filter_see_through': (
    page: htmlPage('', css: 'html{filter:invert(1);background:rgba(0,0,0,.5)}'),
    light: ('ffffff', 'ffffff'),
    dark: ('ffffff', 'ffffff'),
  ),
  'root_filter_dark': (
    page: htmlPage(
      '<main style="height:100px;background:#fafafa"></main>',
      css: 'body{background:#fafafa}$_dark{html{filter:invert(1)}}',
    ),
    light: ('fafafa', 'fafafa'),
    dark: ('050505', '050505'),
  ),
  'body_filter': (
    page: htmlPage(
      '<main style="height:100px;background:#fafafa"></main>',
      css: 'body{background:#fafafa;filter:invert(1)}',
    ),
    light: ('050505', 'fafafa'),
    dark: ('050505', 'fafafa'),
  ),
  // What the page is too short for is filled all the same.
  'short_gradient': (
    page: htmlPage('<main style="height:100px"></main>', css: 'body{background:linear-gradient(#ff0000,#ff0000)}'),
    light: ('ff0000', 'ff0000'),
    dark: ('ff0000', 'ff0000'),
  ),
  'root_and_body': (
    page: htmlPage('<main style="height:100px"></main>', css: 'html{background:#101418}body{background:#fafafa}'),
    light: ('fafafa', '101418'),
    dark: ('fafafa', '101418'),
  ),
  'dark_card': (
    page: htmlPage(
      '<main style="height:200px;background:#fafafa" class="m"></main>',
      css: 'body{background:#fff}$_dark{body{background:#101418}.m{background:#202830 !important}}',
    ),
    light: ('fafafa', 'ffffff'),
    dark: ('202830', '101418'),
  ),
};

void main() {
  for (final policy in LayoutPolicy.values) {
    group(policy.name, () {
      late final Map<String, Drawn> drawn;
      setUpAll(
        () => drawn = withPages({
          for (final MapEntry(:key, :value) in _pages.entries) key: value.page,
        }, (pages) => drawPages(pages, policy: policy, dark: true, points: [(50, 50), (50, 700)])),
      );
      for (final MapEntry(key: name, value: page) in _pages.entries) {
        test(name, () {
          (String, String) painted(String shot) {
            final Drawn(:colors, :errors) = drawn[shot]!;
            expect(errors, isEmpty);
            return (colors['50,50']!, colors['50,700']!);
          }

          // Nothing of the window is left open: what is under it would show.
          (String, String) solid((String, String) of) => ('${of.$1}ff', '${of.$2}ff');
          expect(painted('$name 390'), solid(page.light), reason: 'in the light scheme');
          expect(painted('$name 390 dark'), solid(page.dark), reason: 'in the dark scheme');
        });
      }
    });
  }
}
