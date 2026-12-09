# Patches to css_box

This tree is css_box at commit `54fe5ee` of `github.com/wenkaifan0720/css_box`
(the pub release 0.1.3; that checkout's HEAD, `8a35880`, is 0.1.1). It is
copied here so the emitted code and the harness can use it as a path
dependency (`h2f/emitter/harness/pubspec.yaml`) until the patches below
are upstream.

Apart from these patches the tree is the archive of `54fe5ee` as it is
(`git archive 54fe5ee`; `diff -r` against it shows only the files named
here). With the patches, the whole suite passes: `flutter test` in this
directory, 2366 tests (the two tests patch 1 changes included).

## 1. LineBox: a word past the room hangs, and the other words keep the room

- **What.** `lib/src/linebox.dart`. When the room is narrower than the
  paragraph's longest word, LineBox lays the paragraph out at that word's
  width so the word stays whole (`_room`). Before this patch, every other
  line was also set at that wider width. Now the words are broken again
  greedily in the real room (`_rebroken` / `_rebreak`):
  - each word's box comes from the paragraph Skia laid out;
  - soft wrap opportunities are spaces, a zero-width space, a hyphen
    between letters or digits, ideographs, and a forced break;
  - widths fit on Blink's 1/64 px grid;
  - each new line is painted as a band clipped from the laid-out
    paragraph and moved into place;
  - the height, the dry layout and both intrinsic heights count the new
    lines.

  The rebreak runs only for a plain `RenderParagraph` child: soft wrap
  on, no max lines, no ellipsis, no children, left to right, `keepWords`,
  not `anywhere`, not grown. It returns null, and nothing changes, where
  the lines come out as Skia's.
- **Why.** CSS hangs a word too wide for its line out of the line, alone
  (css-text-3 5.5), and sets the rest in the line's own width. The widened
  layout put more words on each line than Chrome does. Example: a 13.8px
  table header (`Selected + focus (keyboard only)`) came out 2 lines tall
  where Chrome has 5 (h2f `fixtures/states`, the study pages' state tables).
  States base edges_ok went from 0.452 to 0.647 with this patch and the
  emitter's `translate` fix.
- **Test.** `test/linebox_word_past_room_test.dart` (new, 4 cases):
  - 5 lines at 13.8px, the same in the laid-out size, the min intrinsic
    height and the dry layout;
  - `incomprehensible a b` at 20px gives 2 lines;
  - NEGATIVE: a room wide enough for everything gives 1 line;
  - NEGATIVE: `Selected keyboard` at 10px gives 2 lines (CSS's lines
    already).

  `test/linebox_word_held_share_test.dart` (n1) and
  `test/linebox_word_whole_share_test.dart` (n2) pinned the old widened
  layout: "the line box sets 4" where CSS sets 6. They now expect CSS's 6
  and are renamed "keeps the word whole and sets the rest in the room".

## 2. InlineFlow: a box that holds only a hung space on a line has no fragment there

- **What.** `lib/src/inline_flow.dart`, the "boxes still open at the
  line's end" loop: `_onlyHung(line, box)` skips the fragment of an
  inline box when all of these hold:
  - it opens on that line;
  - it has no start margin, border or padding;
  - everything of it on the line is collapsible spaces, which hang off
    the end and are removed (or nothing at all).
- **Why.** Blink takes a collapsible space at the end of a line off the
  line (css-text-3 4.1.3). A box opened just before that space has nothing
  on the line, and `getClientRects` gives no rectangle for it there. A
  price's ` /mo` span wraps at its own leading space, and Chrome reports it
  on the second line alone. The flow gave it a fragment at the end of the
  first line as well, so the span was two lines tall and as wide as the
  column (h2f `fixtures/states` pricing-visualizer e149: 22 by 15 in
  Chrome, 98 by 51 before).
- **Test.** `test/inline_flow_hung_space_box_test.dart` (new, 3 cases):
  - the span is the second line's content area alone;
  - NEGATIVE: with a start padding, the span keeps its edge on the first
    line;
  - NEGATIVE: with a word on the first line, the span starts there.

## 3. TableBox: a floor with no ceiling is the width the table was given, at least

- **What.** `lib/src/table.dart`, `RenderTableBox._layout`: constraints
  with a minimum width and no maximum (what `Spill(axis: horizontal, fill:
  true)` hands down) lay the table out with the minimum as the width it
  was given. The table is that width, or its columns' minimums where those
  are more.
- **Why.** A `width: 100%` table whose columns need more than its box is as
  wide as they need (CSS 2.1 17.5.2), and Chrome reports the table box
  that wide. Flutter cannot size a child past a tight width. So the
  emitter puts such a table under a Spill, which keeps the box's room for
  its parent and lifts the ceiling for the table. With no ceiling, the
  table took its max-content width, past the room even where its words
  could wrap. Examples (h2f `fixtures/states`):
  - study3-try-na-0 e60 is 405.5 wide in a 274 column;
  - frosted-focus-real-glass e117 is 407.6 wide in 296.
- **Test.** `test/table_floor_without_ceiling_test.dart` (new, 3 cases):
  - a table of two 150 columns in a 200 room is 300, the Spill 200;
  - NEGATIVE: a table whose cell can wrap (40 to 490) is the room's 200,
    not 490. This case fails without the patch;
  - NEGATIVE: a tight width is the table's width, as before.

## 4. FaceMetrics: a face's vertical metrics, rounded at each size as Blink rounds them

- **What.** `lib/src/face_metrics.dart` (new, exported). `FaceMetrics`
  holds a face's `hhea` ascender, descender and line gap, OS/2's x-height
  and `unitsPerEm`, plus `macTaller` for the faces Blink on macOS raises.
  At a font size it gives:
  - `ascentAt` and `descentAt`, each rounded to a whole pixel. Under
    `macTaller`, the ascent gains `floor((a + d) * 0.15 + 0.5)`;
  - `lineGapAt`;
  - `xHeightAt`, to 3 decimals, or half the size where the face has no
    x-height;
  - `baselineIn(lineHeight, size)`: the ascent plus the floor of half the
    leading.

  `LineBox(face:)` places the strut's baseline by it where no `ascent` is
  given (`RenderLineBox._strutAscent`). `InlineFont(face:)` falls back to
  it for `ascent`, `descent` and `xHeight`, and its `==` compares
  through those getters.
- **Why.** Blink sets a line's baseline from the face's ascent and descent,
  each rounded at the used size (`FontMetrics::AscentDescentWithHacks`).
  On macOS it adds 15% of the content area to the ascent of Times,
  Helvetica and Courier, and floors half the leading over the ascent
  (`CalculateLeadingSpace`). Before, the emitter wrote the ascent and
  descent in pixels for every size a page used. With the face stated once,
  css_box computes those pixels at each size, the way Chrome does.
- **Test.** `test/face_metrics_test.dart` (new, 3 cases):
  - the pixels at a size round as Blink rounds them;
  - an InlineFont with a face is the one with the numbers;
  - a LineBox with a face lays out as the one with its ascent.

`test/inline_flow_face_test.dart` also checks the block-relative baseline and
line height measured in Chromium 156 for DM Sans, Archivo and the SF Pro
stand-ins. The emitter can keep an ordinary Flutter Text where its painted
baseline agrees, and state the CSS line height where SkParagraph would round
the sum of the raw metrics differently. [Chromium font metrics](https://chromium.googlesource.com/chromium/src/+/refs/tags/156.0.8078.4/third_party/blink/renderer/platform/fonts/font_metrics.cc#117)
and [half-leading](https://chromium.googlesource.com/chromium/src/+/refs/tags/156.0.8078.4/third_party/blink/renderer/core/layout/inline/line_utils.cc#32).

### Line wrapping in simple blocks

The emitter also uses the existing InlineFlow breaker for simple balanced
headings. Chromium 156 scores the breaks first for up to six greedy lines.
Its fallback bisects the available width until the gap is at most one CSS
pixel at unit zoom. `test/simple_text_wrap_test.dart` checks the words on
each line at 375, 390 and 430 px using the bundled Inter face.
[Chromium strategy](https://chromium.googlesource.com/chromium/src/+/refs/tags/156.0.8078.4/third_party/blink/renderer/core/layout/inline/inline_layout_algorithm.cc#154)
and [bisection](https://chromium.googlesource.com/chromium/src/+/refs/tags/156.0.8078.4/third_party/blink/renderer/core/layout/inline/paragraph_line_breaker.cc#217).

For simple prose with `text-wrap: pretty`, InlineFlow checks the greedy
last line before measuring break candidates. If the line holds one word
narrower than a third of its room, it scores the final four lines. Slack
is squared on the preceding lines. The last line has no slack cost and a
break before the final word incurs an orphan penalty. Fewer than three
break opportunities or an optimal solution with a different line count
keeps the greedy breaks. The same test covers a short last word and a
paragraph that fits on one line. [Chromium score and eligibility](https://chromium.googlesource.com/chromium/src/+/refs/tags/156.0.8078.4/third_party/blink/renderer/core/layout/inline/score_line_breaker.cc#24)
and [window sizes](https://chromium.googlesource.com/chromium/src/+/refs/tags/156.0.8078.4/third_party/blink/renderer/core/layout/inline/score_line_break_context.h#17).

## 5. Tracks: a span with an end and no start counts back from the end

- **What.** `lib/src/tracks.dart`. A `TrackCell` with `columnEnd` (or
  `rowEnd`), no start, and a span over 1 covers that many tracks back from
  the end line (`_written`): `grid-column: span 2 / 5` is `columnEnd: 4,
  columnSpan: 2`. Before, the start was auto and the item took the one
  track before its end. A span that runs past the explicit grid's start makes
  implicit tracks in front of it, as a negative line does.
- **Why.** css-grid-1 8.3: "If the placement contains two spans, remove the
  one contributed by the end"; a span with a line at the other edge is
  definite. Taffy `grid_grid_overlarge_span_to_negative_end`
  (`repeat(3, 10px)`, `span 10000 / -1`): Chrome draws the item over all
  three columns, [0,80,30,20]; css_box drew it in the last, [20,80,10,20].
- **Numbers.** On the emitter at `afe62d22`: Taffy dev +1/−0; WPT dev
  0/0 over the 596 pages that use `Tracks`.
- **Test.** `test/tracks_span_back_from_end_test.dart` (new):
  - `span 10000 / -1` covers the three columns from the left edge;
  - `span 2 / 4` covers the second and third columns;
  - NEGATIVE: an end alone is one track, the one before it;
  - NEGATIVE: with both lines the span says nothing.

## 6. Tracks: fr columns of a grid sized by its content are found in the width it comes to

- **What.** `lib/src/tracks.dart`. A grid whose width is its content's
  (`known.w == null`) and that has a flexible column (`_flexColumns`:
  an `fr` track, or one inside `minmax`, `repeat` or auto-repeat) is
  laid out a second time at the width the first pass came to, as one with
  a bare percentage already is. In that second pass the fr is found in a
  definite space (css-grid-1 12.7.1), where factors that sum under 1 count
  as 1 and leave the rest of the space free.
- **Why.** In the first pass the fr comes from the items' max-content
  contributions (12.7.1, indefinite space), which fills the grid however
  small the factors are. Chrome sizes the grid from that pass and then
  lays the tracks out in the width it found. With `0.2fr 0.3fr 0.5fr`
  and a 60px item spanning the first two, the grid is 78 wide and the
  columns are 24, 36 and 9; css_box made the last column 18.
- **Numbers.** On the emitter at `afe62d22`: Taffy dev +1/−0; WPT dev
  0/0 over the 596 pages that use `Tracks`.
- **Test.** `test/tracks_fr_sum_below_one_test.dart` (new), the grid in a
  `Stack` at the top left as the emitter stands an absolutely positioned box:
  - `0.2fr 0.3fr 0.5fr` with a 60px span-2 item: grid 78; columns 24, 36,
    9;
  - NEGATIVE: `1fr 2fr` around a 30px item is 90, 30 and 60;
  - NEGATIVE: in a 200px grid the last column is 100.

## 7. NaturalSize: a picture of a known natural size, sized as it will be once it arrives

- **What.** `lib/src/natural.dart` (new). `NaturalSize(width:, height:)`
  and `RenderNaturalSize` size a box as Flutter's `Image` sizes the
  decoded picture (`constrainSizeAndAttemptToPreserveAspectRatio` of the
  natural size), in layout, dry layout and the intrinsics. Its min-content
  width is its natural one too, as a picture's is in CSS (`Image` reports
  0). The child is laid out tight at that size.
- **Why.** A picture whose `width` and `height` are both `auto` is its
  natural size where nothing else sizes it. Where it is given one length (a
  flex line stretches it, a grid area or two insets hold it), the other
  follows its natural ratio (CSS 2.1 10.3.2, 10.6.2). The emitter knows
  each picture's natural size (FORMAT v2.4 `pictures`/`natural`), but an
  `Image` sizes from the picture only once it has decoded, and a
  `SizedBox` of the natural size ignores what the parent gives. In WPT
  css/css-flexbox/flex-cross-size-border-box-001, a 1x1 picture stretched
  across a 180 row is 180x180 in Chrome and was 1x180 under the SizedBox
  (lane I's v6e: 11 dev pages lost to it).
- **Test.** `test/natural_size_test.dart` (new, 5 cases):
  - with nothing else sizing it, it is its natural size;
  - given its height (a FlexLine's stretch), its width follows the ratio;
  - given its width, its height follows the ratio;
  - NEGATIVE: a SizedBox of the natural size stays 1 wide in the row;
  - its min-content width is its natural width.

## 8. FlexLine: down a column a stated height and a percentage margin make the margin box together

- **What.** `lib/src/flex_line.dart`, `_measureItem`. Down a column the
  item's stated main size and its cap grow by the percentage margin the item
  holds inside itself (`FlexCell.marginFraction`, resolved against the
  line's width). The result is floored at 0.
- **Why.** A block's vertical margins are shares of its containing block's
  width (CSS 2.1 8.3), and a stated height is its border box's (10.6.3).
  The emitter puts the margin inside the item (an `Inset` of shares of the
  room), so the item's length along the column is the height plus those
  margins. Along a row the emitter folds the share into the size's own
  fraction; down a column a fraction is of the height, so only the line can
  add it. In a 50px column, `height: 10px; margin: -10% 0` is a margin box
  0 long, with the box at -5 and the next at 0. css_box made the item 10
  long and its box 20.
- **Numbers.** On h2f-i `7c3878c3`, full run v8 vs v7: Taffy dev +2/−0
  (block_block_margin_y_simple_negative_percentage_other,
  ..._sibling_collapse_positive_and_negative_percentage), Taffy held-out
  +3/−0, WPT dev 0/0, WPT held-out 0/0. The Taffy pages where margins
  collapse with percentage margins still fail: they collapse in the emitter,
  which counts no share.
- **Test.** `test/flex_column_margin_share_test.dart` (new, 5 cases):
  - `height: 10px`, margins −10% of 50: the box at −5, the next at 0, the
    line 10 long;
  - margins 10%: the box at 5, the next at 20;
  - a cap (`max`) is the border box's too: 30 capped at 10 stays 10, the
    line 20;
  - NEGATIVE: with no stated height the item is its content and the
    margins;
  - NEGATIVE: along a row a vertical share is no part of the width.

## 9. PictureTile: the tile laid in an area inset in its box

- **What.** `lib/src/picture_tile.dart`, `PictureTile.inset` (new,
  `EdgeInsets.zero` by default; `RenderPictureTile.inset`). The tile is
  sized, placed, rounded and spaced in the box less `inset`, and drawn over
  the whole box. A negative inset is an area bigger than the box.
- **Why.** A background layer is laid out in the box `background-origin`
  names and painted in the one `background-clip` names (css-backgrounds-3
  3.7, 3.8). By default these are the padding box and the border box. The
  emitter put the tile in the origin box, so a picture that covers the
  padding box was cut at the border, though CSS draws it under a
  transparent border too. In WPT css/css-backgrounds/background-size-cover-002,
  a 50x100 padding box with a 50px transparent right border shows the
  picture across all 100px; the tile drew 50px of it.
- **Numbers.** In lane I's C3 commit that uses it (h2f emitter, raster
  picture layers as tiles).
- **Test.** `test/picture_tile_test.dart`, group `inset` (6 cases):
  - the tile is placed from the area's corner;
  - a position share is of the room the area leaves;
  - a size share is of the area;
  - a negative inset is a bigger area;
  - NEGATIVE: no inset is the box itself;
  - drawn: tiles repeat from the area out into the inset (x 0 lit with
    `inset: left 3`).

## 10. Tracks: the grid's own min-size counts an auto-repeat

- **What.** `lib/src/tracks.dart`, `Tracks.minWidth` and `Tracks.minHeight`
  (new, null by default). They are the grid container's own min-size, as
  its content box's. The run reads them with any minimum handed down in the
  constraints, so the intrinsic size is read with them too.
- **Why.** Where a grid has no size and no max-size along an axis, an
  `auto-fill` or `auto-fit` repeats as FEW times as meet its min-size,
  rounded up (css-grid-1 7.2.3.2). Asked for its intrinsic width, Tracks
  knew no min-size, so it repeated once. In WPT
  css-grid/grid-definition/grid-auto-repeat-aspect-ratio-001, an inline grid
  of `repeat(auto-fill, 50px)` at `min-height: 60px; aspect-ratio: 1` is two
  columns, 100 square; it was drawn 60 square.
- **Numbers.** In lane I's C3 commit that uses it (h2f emitter, the grid's
  min-size for an auto-repeat): WPT dev 1 page gained, 0 lost.
- **Test.** `test/tracks_auto_repeat_min_test.dart` (6 cases):
  - a min-width of 60 repeats a 50px track twice (100 wide);
  - a min-width the tracks meet exactly is that many;
  - one past it is one more;
  - the gap counts;
  - NEGATIVE: with no min-size an auto-fill repeats once;
  - NEGATIVE: a template with no auto-repeat is not added to.

## 11. PictureTile: a tile laid once ends at its own edge, solid

- **What.** `lib/src/picture_tile.dart`, `RenderPictureTile.paint` and
  `_TileLayer`. Along an axis the tile does not repeat, the picture is drawn
  only over the tile's own extent, with `TileMode.clamp`. Before, it was
  drawn over the whole box with `TileMode.decal`. A hole (`BlendMode.srcOut`)
  still covers the box past the tile, faded out as before.
- **Why.** A raster tile is drawn scaled where its raster isn't the cell's
  size: over 4096 device px, or at another device scale. Filtered sampling
  then reads past the last texel, and decal blended that texel with the
  transparent outside. Chrome ends a no-repeat image solid at its edge. In
  WPT css-backgrounds/background-image-large-with-auto, a 1000x10 green
  picture at `10000px auto` had its first column at 75,165,75, where
  Chrome has 0,128,0.
- **Numbers.** Drawn over the 289 pages whose emission has a PictureTile
  laid once along an axis:
  - WPT paint dev: 130 pages, pass 26 -> 31, pixels 0.853 -> 0.864, 0 lost
    (1 page 0.9994 -> 0.9988);
  - WPT paint held-out: 144 pages, unchanged;
  - WPT: dev 2 gained, held-out 2 gained;
  - E's dev: hang.plans.2 still passes.
- **Test.** `test/picture_tile_test.dart`, group `laid once` (3 cases):
  - a scaled raster (8192 wide, rastered at 4096) keeps its first column
    solid;
  - NEGATIVE: nothing is drawn past the tile along an axis it is laid once;
  - NEGATIVE: a repeated axis is still covered past the tile.

## 12. InlineFlow: the strut from the style and a face

- **What.** `lib/src/inline_flow.dart`, `InlineFlow`. `font` is optional;
  a new `face` (`FaceMetrics`) stands for it: the strut is then
  `InlineFont(size: fontSize, lineHeight: height * fontSize, face: face)`
  of the flow's style merged over the ambient `DefaultTextStyle`, or the
  face's own ascent, descent and gap where the style says no height
  (`line-height: normal`). A stated `font` wins.
- **Why.** The emitter stated each flow's strut beside a style that already
  says its size and line height (`InlineFont(size: 15, lineHeight: 24.375,
  face: dmSans)` next to `TextStyle(fontSize: 15, height: 1.625)`): the
  same numbers twice, on every paragraph. With a page's text style in a
  `DefaultTextStyle` (M5 1e), most flows now state only the face.
- **Numbers.** The emitter writes `face:` only where `height * fontSize`
  is the strut's line height to 1e-3, so the boxes are the same; dev and
  bench guards on h2f-e unchanged (boxes 1.0, pixels 0.9981 and 0.9997).
- **Test.** `test/inline_flow_face_test.dart` (new, 5 cases):
  - the style's size and height make the strut the stated font would;
  - they may come from the ambient `DefaultTextStyle`;
  - the flow's own style is over the ambient one;
  - with no height, the line is the face's ascent, descent and gap;
  - NEGATIVE: a stated font wins over the style.

## 13. Resolve percentage widths in an absolutely positioned shrink-to-fit column

CSS Sizing 3 §5.2.1 and CSS 2.2 §10.3.7 resolve cyclic percentage widths after the
containing block has an intrinsic width. An initially unbounded column skipped
that pass. Use its finite measured width for the second pass. In
`flex_line_shrink_to_fit_percent_test.dart` the percentage child grew from 0 to
200px, matching the fixed-width sibling. The complete suite passed 2,397 tests.

## 14. Offer a grid area's width while measuring auto rows

CSS Grid 1 §6.4 resolves percentage padding against the grid area's inline
size. With `TrackCell.room`, offer the area during row sizing as well as final
placement. A 50%-wide item with 3% padding in a 200px area now contributes
12px to its row, up from 0px. The complete suite passed 2,398 tests.

## 15. Use the padding edge for an absolutely positioned automatic grid line

CSS Grid 1 §§9.1–9.2 use the container’s padding edge for an automatic or
nonexistent line. `Tracks.containerPadding` supplies the physical distances
from the existing track origin. Its default is zero. In the RTL regression
the valid column line stays at x=100 and the out-of-range row starts at
y=−7 instead of y=0. The complete suite passed 2,399 tests.

## 16. Resolve exterior flex-item percentage margins

CSS Flexbox 1 §§4.2, 8.3 and 9.7 size and align the item's border box after
accounting for its margins. `FlexCell.marginShare` resolves each side against
the container's inline size. It defaults to zero. The regression uses a 100px
row and 5% margins. The first item's border box is 40×50 at (5, 5), compared
with the previous emitter's 45×40 at (5, 5). The sibling keeps its 50px
minimum width. The complete suite passed 2,400 tests.

## 17. Paint sideways Latin lines in vertical-lr column order

CSS Writing Modes 4 §§3.2 and 5.1 lay vertical-lr columns left-to-right
while turning their sideways glyphs clockwise. A clockwise RotatedBox
alone places the first column on the right. The optional
`LineBox.reverseLines` paints the bands of a uniform plain paragraph
from the bottom up before rotation. Hit testing uses the same band offsets.
The 20×30px paint regression uses two columns of different lengths. At
y=20, the ink moved from the right column to the left one while the box
kept both dimensions. The full suite passed 2,401 tests.

## 18. Keep the full blur source when an ancestor clips the backdrop

Filter Effects 2 §§2.1 and 3 apply backdrop-filter to the source within
the element’s border box before compositing the clipped result. Flutter
can bound a backdrop layer to an ancestor’s narrower clip. The additive
`ClippedBackdropBlur` maps the on-screen source into that layer, scales
the Gaussian sigma with it and restores the output coordinates before
painting the child. It resolves the clip again when a retained layer moves.

On the 430px Product promo, the carousel clips the button at x=390.
The pixel at (373, 407) changed from RGB (69, 68, 69) to (128, 127, 129).
Chrome paints (126, 125, 126). The largest region fell from 520px to 0
and full-frame RGB mean fell from 0.9268 to 0.8287. The regression checks
the same blurred stripe before, during and after narrowing an ancestor
clip around a repaint boundary. The complete suite passed 2,402 tests.

## 19. Snap coincident rectangular background edges

CSS Backgrounds 3 §2.7 defines the background painting area. Blink snaps
the edges of the axis-aligned rectangle before rasterizing its layers.
Two Flutter fills at the same fractional edge can blend with the backing
twice. `SnappedBackground` supplies the snapped logical rectangle to the
existing decoration painter. The child keeps its fractional bounds.

On Scorebug at 768px, the title and its backing start at y=757.375 and
the sticky navigation crosses them at y=766.609. The two seams fell from
193px and 201px to zero. Both sampled rows now match Chrome's burgundy
(118, 13, 54), and the full-frame mean fell from 2.3472 to 1.9496.
The regression checks both sides of a half-pixel boundary at device
pixel ratio 2 and verifies that the child retains its layout coordinates.
The complete suite passed 2,403 tests.

## Align collapsed auto-fit lines with the occupied tracks

CSS Grid §7.2.3.2 keeps the line indices of collapsed auto-fit tracks. In the
220px RTL development probe, an absolute area spanning two collapsed tracks
moves from x=0 to x=180. Its width stays zero and the occupied track stays
at the right edge.

## Size an automatic wrapping column to the longest run under its height limit

CSS Flexbox §§9.3 and 9.9.1 size the column after line collection. With a
100px ceiling, four 38px items make two 76px runs. The development probe's
column height falls from 100px to 76px. A definite height still fixes the box.

## Let a flex item grow beyond its ratio-transferred cross maximum

CSS Flexbox §§9.2 and 9.7 apply the cross-size cap when deriving a flex
basis from an aspect ratio. The main axis can then grow independently.
In the 120px row probe, the ratio item grows from 80×40 to 106×40 and
the 14px sibling starts at x=106.

## Resolve a grid item's intrinsic width at its assigned row height

CSS Grid §11.5 repeats inline sizing after the rows establish a block size.
CSS Sizing §4.1 transfers a resolved percentage height through a preferred
aspect ratio. The optional TrackCell.atHeight and FlexCell.widthFromHeight
carry that information through a stretched grid item and a block container.
A 40px row with a half-height descendant at a 1.5 ratio contributes 30px
to the column. The focused probe's middle box grows from 0×40 to 30×40,
and the descendant from 0×20 to 30×20.

## Paint a stacking context in a static flex item with its line's positioned layer

CSS 2.1 Appendix E, step 8: a stacking context of `z-index: auto` (an
opacity under 1, a filter, a transform) paints in the z-index 0 layer of
its stacking context, after every static box in it, even when it sits
inside a static box that paints. In the M1 held-out shape, a photo with
`filter: brightness(0.9)` sits in a static item whose background is a
circle. The next item, a 120px black circle pulled back by
`margin-left: -26px`, covered the photo in document order, where Chrome
paints the photo over it. The item's own background stays under it.

`Lifted` marks such a box. At paint time it hands itself to the nearest
`FlexLine` with `liftScope: true`, past nearer lines such as its
wrapper's own centring line. That line paints it after its items, at its
translation and by `Lifted.z`. Its layout and hit testing are unchanged.
It paints in place where no line takes it, or where a repaint boundary or
a transform other than a translation lies between it and the line. The regression samples three
pixels of a 40px item with a centred 20px lifted box and a later item
pulled 30px back over it: the lifted box is over the later item, the
item's background is under it, and an unlifted box is covered. Two more cases: a line
that takes no lifts, and a lift past a nested centring line. The complete
suite passed 2,416 tests.

## Paint a picture that fills its box on whole pixel edges

Blink snaps a replaced image's paint rect before scaling it to the device. Flutter draws it at the box's fractional edges, and a strip
a pixel wide along each edge blends with what lies under it. In the M1
held-out set, a cover photo in a column 124.67px wide was 99px off on one
page, with a mean of 2.86.

CSS Images 3 §§5.5–5.6 defines the size and position of the fitted image.
For a cover photo with known natural dimensions, `SnappedPicture` rounds
the fitted image and the containing box independently in logical pixels,
then clips the paint to the box. A filling photo needs only the containing
box. Layout and hit testing use logical coordinates. Under a transform
other than translation, the crop is painted without rounding the edges.

At 1×, a 20.5px box starting at 2.25 covers pixels 2 through 22. The
unsnapped control blends both edge pixels. At 2×, the same box covers
device pixels 4 through 45. A 40×10 split-color photo covering the 1×
box puts its color boundary at pixel 13 and leaves pixels 1 and 23 clear.
A script-disabled Chrome capture of this split image changes from white to
black to green and back to white at x=2, 13 and 23 at 1× and x=4, 26
and 46 at 2×. The pixel tests assert those same transitions.

## 20. Snap both edges of a collapsed border's half-width

CSS 2.1 §17.6.2 divides a collapsed border between neighboring table
cells. A 1px rule contributes 0.5px to each cell's layout. When painting a
rectangular border, SnappedBackground snaps the inner and outer edge of
each half independently. A translucent rule crosses the shared pixel once,
including when the cells meet on a half pixel.

On the 1440px study3-try-na-0 base frame the final table row ends at
y=679.5. Its 1,322px bottom rule contained RGB (43, 34, 79) instead of
Chrome's (53, 42, 96). The corrected rule disappears from the score and
the frame's largest region falls to 281px. The regression test checks two
neighboring translucent half borders at two fractional positions. The
complete suite passed 2,407 tests.

## 21. Keep visible overflow inside a blend group

Compositing and Blending 1 §§5.1 and 8.2 blend a group's complete painted
content with its backdrop. A translated child may extend beyond the group's
layout box. `Blend` now lets the enclosing canvas clip bound its temporary
layer. This also preserves child overflow in an isolated group.

On print-x-57 at 390px, the bounded blend group left a 626px region where
blue and pink decorations extend past their buttons. Preserving those
decorations reduced the largest region to 54px and the mean from 2.2749
to 1.2153. At 1440px, print-x-58 fell from 233px to 59px. The regression
samples translated paint ten pixels outside a multiply group's right edge.
The complete suite passed 2,408 tests.

## 22. Resolve polygon length comparisons against the reference box

CSS Shapes 1 §3.1 and CSS Values 4 §10.2 allow polygon coordinates such
as `max(0px, 50% - 2px)`. Their result depends on the reference box at
paint time. Optional `resolveX` and `resolveY` functions on ClipPoint take
the current width and height independently. Linear coordinates retain
their existing fixed length and share.

On study5-x-0 at 1440px the clipped fill of e152 is a diamond. The prior
emitter skipped the entire polygon at its first comparison and painted a
square. The 136px component disappears and the largest remaining region is
55px. The regression checks the result on both sides of the comparison
threshold and checks that changing a coordinate invalidates the clip.
The complete suite passed 2,409 tests.

## 23. Snap CSS background fills before an axis-aligned scale

CSS Transforms 1 §3 establishes the scaled element's local coordinate
system. Blink snaps a background's edges there before scaling it, and
snaps the transform's origin in the outer paint space. The optional
`SnappedBackground.beforeScale` enables this behavior for a single
axis-aligned scale about the box origin. Other transforms keep their
existing placement. This changes painting only.

On agy6-phone-screens-3 at 1440px the 252px component along e58 disappears.
At (210,495) Flutter's RGB changes from (210,209,203) to (228,226,221),
matching Chrome. The regression samples a two-pixel stripe before and
after scaling and checks its fractional layout origin in both cases.

## 24. Clip scaled content at the snapped rounded padding edge

CSS Overflow 3 §3.1.2 defines a rounded overflow clip at the padding
edge. SnappedClipRRect aligns this clip's straight edges with the painted
background and keeps the original antialiased corner arcs. Child layout,
paint offsets and intrinsic sizes stay fractional.

On the scaled phone, the desktop bottom edge dropped from 248px to a
largest remaining component of 84px. The desktop frame passes. On the
390px frame the 257px top edge also disappeared, and the largest remaining
component is 84px. An antialiasing control with a hard clip cleared the
same straight edges, but the rounded clip has a lower mean difference at
both widths. The regression checks full coverage at the straight edge,
partial coverage along the curve, and the child's fractional position.

## 25. Keep one pixel for a fill thinner than a pixel

Blink paints a box on its pixel-snapped rect (`PixelSnappedIntRect`,
`SnapSizeToPixel` in `layout_unit.h`): each edge rounds, and a side
longer than four LayoutUnits that would round to nothing keeps one pixel.
SnappedBackground and SnappedClipRRect rounded both edges on their own,
so a 0.5px divider whose edges rounded together (top 29.5, or 54.75)
painted nothing. Their rect now keeps one pixel there, as Blink's does.
CSS Backgrounds 3 §3.7 sets the painting area; the snapping is Blink's.

On a development probe of five absolutely positioned dividers (height
0.5px, bottom 0, left 76px, rows at 10, 35.25, 60.5, 85.75 and 110.9),
two 299px lines were missing. Both now paint Chrome's 1px row at full
colour; the largest region falls from 299px to 0 and the mean from 1.468
to 0.000. The regression checks three half-pixel fills on both sides of
a rounding boundary and one under four LayoutUnits, which still paints
nothing.

## Tracked text starts at the cluster origin

Blink adds letter spacing to each cluster’s trailing advance. SkParagraph
also moves the line’s ink by half the first eligible cluster’s spacing.
Each InlineFlow text piece is painted as its own paragraph, so subtract
that half spacing at its paint origin for non-cursive text. The piece
retains its measured advance. The positive, zero and negative cases in
`inline_flow_tracking_test.dart` check the ink of adjacent pieces.
[Blink 156 shaping](https://chromium.googlesource.com/chromium/src/+/refs/tags/156.0.8078.4/third_party/blink/renderer/platform/fonts/shaping/shape_result.cc#1007),
[Flutter 3.47 SkParagraph](https://skia.googlesource.com/skia/+/8df24be66531469e576a806749a0202ae26b8d08/modules/skparagraph/src/TextLine.cpp#178).

## Snap the painted baseline of a uniform paragraph

`LineBox` aligns plain text with a known face to that face’s CSS baseline.
SkParagraph rounds the baseline before it translates the line to its paint
origin. When the box starts at a fractional page coordinate, moving the
glyphs by the difference to the *layout* baseline can put them a device
pixel high or low. Paint using the difference to the rounded glyph baseline.
The regression compares the ink at four different quarter-pixel origins.
[SkParagraph baseline snapping](https://skia.googlesource.com/skia/+/8df24be66531469e576a806749a0202ae26b8d08/modules/skparagraph/src/TextLine.cpp#374).

## Guard ScrollPort, furthestEdge, and Sticky against non-finite extents

When a `ScrollBox` is mounted inside an unbounded outer `SingleChildScrollView`
(such as an app frame wrapping a lowered sticky document), a non-finite child or
viewport extent caused `far - view` (`infinity - infinity`) to pass `NaN` into
`ViewportOffset.applyContentDimensions`, painting at `Offset(0, NaN)` and
tripping CanvasKit's `Rect` validator. `RenderScrollPort`, `furthestEdge`, and
`RenderSticky.shift` now guard non-finite sizes and offsets, clamping scroll
extents and sticky shifts to `0.0`.

## Delegate finite-width Compressible intrinsic heights to RatioBox/AspectRatio

When `Compressible` wraps a `RenderRatioBox` or `RenderAspectRatio` with rounded
`naturalHeight` or `aspectRatio`, computing `width * naturalHeight / natural`
could drift by `1e-5`–`6e-3` px from the child's own `width / aspectRatio` layout
height, triggering sub-pixel `RenderFlex` overflows under `IntrinsicHeight` or
`Tracks`. At finite widths, `RenderCompressible` now delegates
`computeMinIntrinsicHeight` / `computeMaxIntrinsicHeight` directly to
`RenderRatioBox` / `RenderAspectRatio` so intrinsic queries match `performLayout`
bit-for-bit (`tracks_compressible_test.dart`).


