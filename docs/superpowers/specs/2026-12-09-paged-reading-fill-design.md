# Paged reading: fill pages, thin page indicator

## Intent

Two problems with paged reading today:

1. Pages can end with up to a third of the screen blank. That is the
   `pageBreaks` rule that moves a whole paragraph to the next page whenever
   moving it keeps the page at least two-thirds full. On articles with short
   paragraphs and section headings the rule fires often, so a page ends
   around a quarter/third full of white — not only around images.
2. The bottom bar is 52px plus safe area and carries two arrow buttons that
   duplicate the swipe, hardware page keys and keyboard shortcuts. The reader
   wants a page that reads like an EPUB: filled text and a quiet page number.

## Goals

- A page ends on the last whole line that fits. A short paragraph that would
  leave a widow moves whole, so a page can end up to that paragraph's height
  (a few lines) short; everything else is filled to the last line.
- A split paragraph keeps at least two of its lines on each side of the
  break: no orphan (one line at the bottom) or widow (one line at the top).
- A heading still never ends a page; it moves with the text that follows.
- Only content that cannot be split (an image, a block taller than a page)
  moves whole, and then only as far as needed. A table currently splits at
  cell lines, so a row can continue on the next page (row grouping deferred).
- The page indicator becomes a thin, text-only strip ("3 / 12"), with no
  arrows, no border, no tap zones and no thick chrome.
- Page turning remains available: vertical swipe, e-reader page keys (volume
  keys when enabled) and keyboard.

## Non-goals

- Adopting an EPUB/Readium rendering engine or library.
- Justified text, first-line indents, hyphenation, two-page landscape spreads
  (possible later, separate work).
- Grouping table rows as unsplittable units; tables keep splitting at cell
  lines for now (follow-up).
- Changing non-paged (scrolling) reading.

## What exists today

- `lib/widgets/page_breaks.dart` walks the laid-out render tree (after
  `MarkdownView` builds Flutter widgets), records every `RenderParagraph`
  line box and every `RenderImage` box, then computes scroll offsets per
  page. That file is a pure function plus the collector; it is fully unit
  tested.
- `lib/screens/article_screen.dart` jumps the scroll view to those offsets,
  paints a cover over the text below the cut, tracks the current page, and
  builds the bottom bar. Progress saving, read state, swipes and hardware
  keys already work and must keep working.
- Content is arbitrary Markdown rendered as native widgets: images stored as
  `eink-img://`, data URIs, tables, code blocks, quotes, lists, inline
  highlights painted over text spans, `SelectionArea` for selections, and
  in-app link/highlight tap handling.

## Libraries evaluated (2026-12-09)

| Library | Why it does not fit |
| --- | --- |
| `flutter_readium` / `flureadium` | Native Readium WebView renderer. Requires Flutter 3.44.8+ (CI pins 3.44.2), AGP 9.1, compileSdk 37 (this app deliberately targets 34 for e-ink firmware). Input is EPUB/WebPub; adopting it replaces `MarkdownView`, highlight painting, `eink-img://` and link handling, and puts a WebView on an e-ink screen. |
| `open_epub` | Discontinued and retracted on pub.dev. Also EPUB-input and an HTML renderer (`flutter_widget_from_html_core`). |
| `cosmos_epub` | EPUB-specific, Isar storage, flip animations and screen-brightness control; far more than a paginator. |
| `flutter_book_reader` | Real `TextPainter` pagination, but for plain-text chapters; it owns the reader UI, page-curl animations, themes and progress store, and has no rich Markdown/image blocks. |
| `paginated_text` | Plain text only, unmaintained for two years, marked WIP. Its break policy is word/sentence/paragraph; paragraph breaks reintroduce exactly the gaps above. |
| `pretext_flutter` | Text measurement helper only, no viewer. Could speed up re-measuring later, not needed now. |

Conclusion: no drop-in library covers "paginate native Markdown widgets with
images, inline highlights and e-ink styling." The existing ~170-line engine
is the right shape and already wired to our renderer and scroll state; only
its break policy needs to change.

## Approaches

- **A (chosen): fill to the last whole line.** Remove the two-thirds
  paragraph move. Keep the orphan rule, add a widow rule, and keep headings
  with their text. Blank space per page drops to at most a short paragraph's
  height — usually one or two lines. Cost: paragraphs split across pages, as
  in most e-readers.
- **B: keep paragraphs whole, cap the waste at ~4 lines.** Move a paragraph
  only when it starts in the last 15% of the page. Still splits most
  paragraphs, and leaves up to four blank lines. Not chosen: strictly worse
  than A for the stated goal.
- **C: keep the two-thirds rule, only stop headings stacking onto moved
  paragraphs.** Small improvement; does not fix the quarter/third-page gaps.
  Not chosen.

## The design

### `lib/widgets/page_breaks.dart`

1. Delete the mid-paragraph move block:

   ```dart
   final first = paragraphs[next.$3].first.$1;
   if (first < next.$1 - eps && first >= start + pageHeight * 2 / 3) {
     y = clear(first);
   }
   ```

2. In `_keepTogether`, after the existing orphan rule, add a widow rule: if
   the paragraph split at `y` has exactly one line left for the next page,
   move `y` up to the top of the line before it, so the next page starts with
   at least two lines. Skip the move when it would empty the page.
3. Keep the heading rule exactly as it is: a heading (or stacked headings)
   immediately above the break moves to the next page with what follows.
   With the paragraph move gone this leaves at most a heading's height blank.
4. Update the doc comment: pages end after the last whole line; paragraphs
   split with at least two lines on each side; only unsplittable content
   moves whole.

### `lib/screens/article_screen.dart`

1. Replace `_pageBar` with a thin indicator: a single centered line such as
   `3 / 12`, roughly 13px type, no border, no arrow buttons, height about 24px
   (plus `SafeArea`), hidden when the article is one page. It is an indicator
   only: no tap zones (swipe, page keys and keyboard turn pages).
2. No other change: page offsets, cover, progress and read-state logic stay
   as they are.

### Tests and goldens

- `test/page_breaks_test.dart`: replace the "paragraph moves over only if the
  page stays two-thirds full" test with a fill test; add a widow test, a
  "near-bottom paragraph splits instead of moving" test and a
  "two-lines-minimum" assertion. Existing heading and orphan tests should
  keep their expectations.
- Regenerate `test/screenshots/goldens/paged_{1,2,3}.png`; the page count may
  change. The goldens are the visual check: pages fill, and a short trailing
  paragraph may move whole, leaving a few lines.
- `flutter analyze` and `flutter test` must pass.

## Decisions

- Keep the custom break engine; adopt no library.
- The page strip is an indicator only; swipe (plus page keys and keyboard) is
  the only page turning. No tap zones, to keep every tap available for links,
  highlights and selection.
- No typographic changes (justification, indents, hyphenation) in this
  change; they are a possible follow-up once pages fill.

## Left to the builder

- Exact bar height, type size and whether to keep a hairline top border.
- Widow-rule edge cases on very small pages; it must never produce an empty
  page or a break that fails to advance.
- Whether a future setting should offer "keep paragraphs whole" for readers
  who prefer it.
