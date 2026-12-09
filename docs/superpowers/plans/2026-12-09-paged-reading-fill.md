# Paged Reading: Filled Pages and a Thin Page Strip — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every paged article fills each page to its last whole line, and the bottom bar becomes a thin, text-only page number with no arrows.

**Architecture:** Keep the existing break engine (`pageBreaks` over the laid-out line boxes) and remove only its two-thirds paragraph-move rule; add an orphan/widow guard of at least two lines per side. Replace the 52px widget in `_pageBar` with a ~24px centered indicator and update the paged tests that drove the old arrows. No new dependencies, no library.

**Tech Stack:** Flutter 3.44.2, Dart, `flutter_test`, golden screenshots.

**Spec:** `docs/superpowers/specs/2026-12-09-paged-reading-fill-design.md`

## Global Constraints

- Flutter 3.44.2 (CI); no new packages.
- E-ink theme: pure black/white, no shadows, animations, splashes or ripples.
- Change paged mode only; scrolling mode must not change.
- Keep the public shapes: `pageBreaks(List<List<LineExtent>>, double, double, {Set<int> headings})` and `collectLines(...)`'s record return.
- `flutter analyze` stays clean; `flutter test` passes.
- Commit messages use a short area prefix, e.g. `Paged reading: ...`.
- Do not commit `AGENTS.md` (currently untracked) or any other unrelated file.

## Review Focus

- **A very short page or a paragraph of three lines must never produce an empty page or a break that fails to advance.** Pinned by Task 1's `[0, 24]` guard test.
- **An image taller than the page must still be cut, not moved off, and must not blank the page.** Pinned by the existing image test in Task 1.
- **A one-page article must show no page strip at all.** Pinned by `paged: a short article has no page bar` in Task 2.
- **With the arrows gone, a vertical swipe must still turn the page.** Pinned by `paged: a swipe up turns the page` and the rewritten indicator test in Task 2.
- **Pages must end within about one line of the bottom** — no paragraph-sized holes. Pinned by Task 1's `[0, 94]` fill test and the regenerated page goldens.

---

### Task 1: Fill pages to the last whole line

**Files:**
- Modify: `lib/widgets/page_breaks.dart:46-107`
- Test: `test/page_breaks_test.dart`

**Interfaces:**
- Consumes: `typedef LineExtent = (double top, double bottom);`
- Produces: unchanged `List<double> pageBreaks(List<List<LineExtent>> paragraphs, double pageHeight, double contentHeight, {Set<int> headings})` and private `_keepTogether` signature.

- [ ] **Step 1: Write the failing tests**

In `test/page_breaks_test.dart`, replace the test named `a paragraph moves over only if the page stays two-thirds full` with these three tests (keep the others):

```dart
test('a near-bottom paragraph splits to fill the page instead of moving', () {
  // Paragraph 2 starts at 70 of a 100px page. Moving it whole left 30px
  // blank; the page now ends at the last whole line (94).
  final starts = pageBreaks([lines(0, 3), lines(70, 8)], 100, 166);
  expect(starts[1], 94);
});

test('a split paragraph leaves at least two lines for the next page', () {
  // A five-line paragraph on a 55px page: it would hold four lines and leave
  // one (the widow). The break moves up one line instead.
  final starts = pageBreaks([lines(0, 5)], 55, 58);
  expect(starts, [0, 36]);
});

test('a short page keeps its widow rather than emptying itself', () {
  // Three lines on a 30px page: two fit above and one below; moving the
  // break up one line would empty the page, so it stays at 24.
  final starts = pageBreaks([lines(0, 3)], 30, 34);
  expect(starts, [0, 24]);
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/page_breaks_test.dart`
Expected: FAIL — `starts[1]` is `70` (the paragraph moves whole) and the widow test returns `[0, 48]`. The short-page test already passes and must keep passing.

- [ ] **Step 3: Remove the two-thirds move and add the widow rule**

In `lib/widgets/page_breaks.dart`, delete this block inside `pageBreaks`:

```dart
      // Mid-paragraph: move the whole paragraph over when that keeps at
      // least two thirds of the page filled.
      final first = paragraphs[next.$3].first.$1;
      if (first < next.$1 - eps && first >= start + pageHeight * 2 / 3) {
        y = clear(first);
      }
```

In `_keepTogether`, replace the loop that only checks the first line with an orphan-and-widow check (keep the rest of the function and its heading loop):

```dart
  // A split paragraph keeps at least two lines on each side of the break.
  for (final lines in paragraphs) {
    final first = lines.first.$1;
    if (first < moved - eps && lines.last.$2 > moved + eps) {
      final above = lines.where((l) => l.$2 <= moved + eps).length;
      final below = lines.length - above;
      if (above < 2) {
        // Orphan: the paragraph would start with a single line here.
        moved = clear(first);
      } else if (below < 2) {
        // Widow: leave two lines for the next page when this page keeps at
        // least two itself; otherwise take the whole short paragraph over.
        moved = clear(above >= 3 ? lines[above - 1].$1 : first);
      }
      break;
    }
  }
```

Update the `pageBreaks` doc comment: a page ends after its last whole line; a paragraph splits only with at least two lines on each side; headings stay with what follows; only content that cannot split (a tall image) is cut.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/page_breaks_test.dart`
Expected: PASS (all tests in the file).

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/page_breaks.dart test/page_breaks_test.dart
git commit -m "Paged reading: fill each page to its last whole line"
```

---

### Task 2: Thin text-only page strip

**Files:**
- Modify: `lib/screens/article_screen.dart:1224-1269`
- Test: `test/reading_settings_test.dart` (the paged tests there drive the old bar)

**Interfaces:**
- Consumes: `_page` (`ValueNotifier<(int, int)>`), `_turnPage(int)`, `PageKeys`, `ReadingSettings.instance`.
- Produces: `_pageBar()` stays private and unchanged in signature; no other code depends on it.

- [ ] **Step 1: Update the existing paged tests to the new UI (they fail first)**

In `test/reading_settings_test.dart`:

1. Change the file's header comment to mention `N / M` without arrows.
2. After `settle`, add this helper:
   ```dart
   Future<void> turn(WidgetTester tester, {required bool next}) async {
     await tester.fling(find.byKey(const Key('articleSwipe')),
         Offset(0, next ? -300 : 300), 1500);
     await settle(tester);
   }
   ```
3. Replace every `await tester.tap(find.byTooltip('Next page'));` followed by
   `await settle(tester);` with `await turn(tester, next: true);`, and the
   same for `Previous page` with `next: false`.
4. Replace the bar-text matchers:
   - `RegExp(r'^Page (\d+) / ')` → `RegExp(r'^(\d+) / ')`
   - `RegExp(r'^Page \d+ / \d+$')` → `RegExp(r'^\d+ / \d+$')`
   - `find.text('Page 1 / $count')` → `find.text('1 / $count')`
   - `find.text('Page 2 / $count')` → `find.text('2 / $count')`
   - `find.text('Page $count / $count')` → `find.text('$count / $count')`
   - In the scroll-mode tests, `find.textContaining(RegExp(r'^Page '))` and
     `find.text('Page 1 / 2')` become
     `find.textContaining(RegExp(r'^\d+ / \d+$'))`.
5. Replace the test `paged: page indicator with arrows only where useful`
   with:
   ```dart
   testWidgets('paged: page indicator is text only and swipe turns pages',
       (tester) async {
     await settings.update(const ReadingPrefs(paginated: true));
     await openArticle(tester, longId);

     final bar = find.textContaining(RegExp(r'^\d+ / \d+$'));
     expect(bar, findsOneWidget);
     final count =
         int.parse(RegExp(r'/ (\d+)').firstMatch(tester.widget<Text>(bar).data!)!
             .group(1)!);
     expect(count, greaterThan(2));
     expect(find.text('1 / $count'), findsOneWidget);
     expect(find.byTooltip('Previous page'), findsNothing);
     expect(find.byTooltip('Next page'), findsNothing);

     await turn(tester, next: true);
     expect(find.text('2 / $count'), findsOneWidget);

     await turn(tester, next: false);
     expect(find.text('1 / $count'), findsOneWidget);

     for (var i = 1; i < count; i++) {
       await turn(tester, next: true);
     }
     expect(find.text('$count / $count'), findsOneWidget);
     final article = await tester.runAsync(() => db.getArticle(longId));
     expect(article!.read, 1, reason: 'the last page is the end: read');
   });
   ```
6. In `paged: no page shows a cut line, top or bottom`, use `turn` for the
   loop's page change, and update the bar matcher as in point 4.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/reading_settings_test.dart`
Expected: FAIL — the old bar still renders `Page 1 / 5` and the `Next page`
tooltip, so `find.text('1 / $count')` and the `findsNothing` tooltip checks
fail.

- [ ] **Step 3: Replace `_pageBar`**

In `lib/screens/article_screen.dart`, replace the body of `_pageBar` with a thin, text-only strip; keep the `ValueListenableBuilder` and hide it for a single page:

```dart
  /// "3 / 12": a quiet page indicator. Pages turn by swipe, page keys and
  /// keyboard; the strip has no arrows and no tap zones. Hidden when the
  /// article fits on one page.
  Widget _pageBar() => ValueListenableBuilder<(int, int)>(
        valueListenable: _page,
        builder: (context, page, _) {
          final (current, count) = page;
          if (count <= 1) return const SizedBox.shrink();
          return SafeArea(
            top: false,
            child: SizedBox(
              height: 24,
              child: Center(
                child: Text('$current / $count',
                    style: const TextStyle(fontSize: 13)),
              ),
            ),
          );
        },
      );
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/reading_settings_test.dart`
Expected: PASS (every test in the file, including the volume-key, cut-line and
short-article tests).

- [ ] **Step 5: Commit**

```bash
git add lib/screens/article_screen.dart test/reading_settings_test.dart
git commit -m "Paged reading: a thin page number instead of the arrow bar"
```

---

### Task 3: Goldens and full verification

**Files:**
- Modify: `test/screenshots/paged_shot_test.dart:99-104`
- Regenerate: `test/screenshots/goldens/paged_1.png`, `paged_2.png`, `paged_3.png`

**Interfaces:**
- Consumes: Task 1's break policy and Task 2's strip.
- Produces: committed goldens that show filled pages and the thin strip.

- [ ] **Step 1: Replace the removed arrow tap in the golden test**

In `test/screenshots/paged_shot_test.dart`, inside `for (var page = 1; page <= 3; page++)`, replace

```dart
      await tester.tap(find.byTooltip('Next page'));
```

with a vertical swipe (the pointer `Listener` key):

```dart
      await tester.fling(
          find.byKey(const Key('articleSwipe')), const Offset(0, -400), 1200);
```

- [ ] **Step 2: Regenerate the goldens**

Run:

```bash
flutter test test/screenshots/paged_shot_test.dart \
  --update-goldens --dart-define=screenshots=true
```

Expected: PASS, with `paged_1.png`, `paged_2.png` and `paged_3.png` updated.

- [ ] **Step 3: Inspect the three goldens**

Open `test/screenshots/goldens/paged_1.png`, `paged_2.png`, `paged_3.png` and confirm: the last text line sits within roughly one line of the strip, the strip shows only `N / M` with no border or arrows, and no page has a paragraph-sized blank at the bottom. If a page still has a large hole, stop and report it — do not commit the goldens.

- [ ] **Step 4: Run the full verification**

Run:

```bash
flutter analyze
flutter test
```

Expected: analyze reports no issues; every test passes (screenshot tests stay skipped without the define).

- [ ] **Step 5: Commit**

```bash
git add test/screenshots/paged_shot_test.dart \
  test/screenshots/goldens/paged_1.png \
  test/screenshots/goldens/paged_2.png \
  test/screenshots/goldens/paged_3.png
git commit -m "Paged reading: refresh page goldens for filled pages"
```
