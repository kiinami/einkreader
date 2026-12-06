# Volume Buttons Turn Pages Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let hardware page buttons that Android reports as volume up/down turn pages in paged reading mode, behind an off-by-default setting.

**Architecture:** A new `ReadingPrefs.volumePageKeys` flag drives a settings switch and enables the behavior. Android's `MainActivity` intercepts volume keys only while a paged article asks it to, forwarding page events over `einkreader/keys` to a small Dart `PageKeys` service that calls the article's existing `_turnPage`. Dart also binds the same keys as a keyboard/desktop fallback.

**Tech Stack:** Flutter 3.44.2 / Dart, Kotlin `FlutterActivity`, `MethodChannel`, `shared_preferences`.

**Spec:** `docs/superpowers/specs/2026-12-06-volume-page-keys-design.md`

## Global Constraints

- CI Flutter is 3.44.2 (`/home/kinami/tmp/sdk/flutter` locally); run `flutter analyze` before tests.
- Preference field is `volumePageKeys`, persisted as `reading_volume_page_keys`, default `false`.
- The behavior applies only when `paginated` is also true.
- Volume down = next page, volume up = previous page; one page per press.
- No SQLite schema change.
- E-ink styling: no animation, shadow or splash; reuse the existing `SwitchListTile` pattern.
- Channel names are exactly `einkreader/keys`; Dart→native `setEnabled(bool)`, native→Dart `page` with `"next"` or `"prev"`.
- Setting off, scroll mode, or no open article: volume keys behave exactly as before.

## Review Focus

- Scroll mode with the switch on: volume keys must keep their normal volume behavior; the article test in Task 3 pins the Dart side, the native default in Task 4 pins the rest.
- Reader closed or setting off: no interception, volume unchanged; manual check in Task 4.
- First/last page: an outward press must not wrap or crash; test in Task 3.
- Holding a page button: repeats must not skip pages; `repeatCount == 0` guard in Task 4, manual check.
- Toggling the switch while an article is open: takes effect immediately; prefs-listener test in Task 3.

---

### Task 1: Persist the preference

**Files:**
- Modify: `lib/services/reading_settings.dart`
- Test: `test/reading_settings_test.dart:85-98`

**Interfaces:**
- Consumes: nothing.
- Produces: `ReadingPrefs.volumePageKeys` (bool, default `false`), accepted by the constructor and `copyWith`, included in `==`/`hashCode`, loaded from and saved to `SharedPreferences` key `reading_volume_page_keys`.

- [ ] **Step 1: Write the failing test**

In `test/reading_settings_test.dart`, extend the existing `preferences persist and reload` test:

```dart
test('preferences persist and reload', () async {
  expect(const ReadingPrefs().volumePageKeys, isFalse);
  await settings.update(const ReadingPrefs(
      fontSize: 22,
      font: ReadingFont.literata,
      margin: 64,
      paginated: true,
      volumePageKeys: true));
  settings.debugReset();
  final loaded = await settings.load();
  expect(loaded, const ReadingPrefs(
      fontSize: 22,
      font: ReadingFont.literata,
      margin: 64,
      paginated: true,
      volumePageKeys: true));
  await settings.update(loaded.copyWith(margin: () => null));
  settings.debugReset();
  expect((await settings.load()).margin, isNull);
});
```

- [ ] **Step 2: Run the test and watch it fail**

Run: `flutter test test/reading_settings_test.dart --plain-name "preferences persist and reload"`
Expected: compile error, `Named parameter 'volumePageKeys' isn't defined`.

- [ ] **Step 3: Implement the field and persistence**

In `ReadingPrefs`: add the field with a doc comment saying hardware page buttons are often volume keys, add the constructor parameter defaulting to `false`, add `bool? volumePageKeys` to `copyWith`, and add it to `operator ==` and `hashCode`.

In `ReadingSettings`: add `static const _kVolumePageKeys = 'reading_volume_page_keys';`, load with `p.getBool(_kVolumePageKeys) ?? false`, and save with `await p.setBool(_kVolumePageKeys, next.volumePageKeys);`.

- [ ] **Step 4: Run the test and make sure it passes**

Run: `flutter test test/reading_settings_test.dart --plain-name "preferences persist and reload"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/services/reading_settings.dart test/reading_settings_test.dart
git commit -m "Reading settings: persist a volume-page-keys preference"
```

---

### Task 2: Settings switch

**Files:**
- Modify: `lib/widgets/reading_settings_panel.dart:96-104`
- Test: `test/reading_settings_test.dart` (after the existing Reading-section test, around line 171)

**Interfaces:**
- Consumes: `ReadingPrefs.volumePageKeys` and `ReadingPrefs.copyWith` from Task 1.
- Produces: a switch labelled `Volume buttons turn pages`, visible only while `prefs.paginated` is true, which persists `volumePageKeys`.

- [ ] **Step 1: Write the failing test**

Add below the existing `the Reading section changes font, margins and paging` test:

```dart
testWidgets('the volume page key switch follows paged reading',
    (tester) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      theme: buildEinkTheme(), home: const SettingsScreen()));
  await settle(tester);
  await tester.tap(find.text('Reading'));
  await settle(tester);

  expect(find.text('Volume buttons turn pages'), findsNothing,
      reason: 'only relevant in paged mode');
  await tester.tap(find.text('Turn pages instead of scrolling'));
  await settle(tester);
  expect(find.text('Volume buttons turn pages'), findsOneWidget);

  await tester.tap(find.text('Volume buttons turn pages'));
  await settle(tester);
  expect(settings.prefs.value.volumePageKeys, isTrue);
  final saved = await tester.runAsync(SharedPreferences.getInstance);
  expect(saved!.getBool('reading_volume_page_keys'), isTrue);
});
```

- [ ] **Step 2: Run the test and watch it fail**

Run: `flutter test test/reading_settings_test.dart --plain-name "the volume page key switch follows paged reading"`
Expected: FAIL, `Volume buttons turn pages` not found after paged mode is enabled.

- [ ] **Step 3: Add the switch**

In `ReadingSettingsPanel`, directly after the existing paged `SwitchListTile`, add:

```dart
if (prefs.paginated)
  SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: const Text('Volume buttons turn pages'),
    subtitle: const Text(
        'For e-readers whose page buttons send volume up/down. '
        'Volume down is next page; volume up is previous page.'),
    value: prefs.volumePageKeys,
    onChanged: (v) => _update(prefs.copyWith(volumePageKeys: v)),
  ),
```

- [ ] **Step 4: Run the test and make sure it passes**

Run: `flutter test test/reading_settings_test.dart --plain-name "the volume page key switch follows paged reading"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/reading_settings_panel.dart test/reading_settings_test.dart
git commit -m "Settings: add the volume page key switch"
```

---

### Task 3: Page keys in the reader (Dart bridge and keyboard fallback)

**Files:**
- Create: `lib/services/page_keys.dart`
- Modify: `lib/screens/article_screen.dart` (imports; `initState`; `_onReadingPrefs`; `dispose`; `_onPageKey`; `CallbackShortcuts` bindings around line 893)
- Test: `test/reading_settings_test.dart`

**Interfaces:**
- Consumes: `ReadingPrefs.volumePageKeys` and `ReadingPrefs.paginated`; the existing `ArticleScreen._turnPage(int delta)`.
- Produces:
  - `lib/services/page_keys.dart`: `class PageKeys` with `static final PageKeys instance`, `void attach(void Function(bool next) handler)`, `void detach(void Function(bool next) handler)`, `void setActive(bool active)`, and `@visibleForTesting void debugReset()`.
  - Channel contract: invokes `setEnabled` with a boolean when the effective state changes; listens for `page` with `"next"`/`"prev"` and calls the most recently attached handler. `MissingPluginException` is swallowed.
  - `ArticleScreen` handles native `page` events and binds `audioVolumeDown`/`audioVolumeUp` in `CallbackShortcuts`.

- [ ] **Step 1: Write the failing tests**

Add to `test/reading_settings_test.dart`, and import `package:einkreader/services/page_keys.dart` plus `package:flutter/services.dart`:

```dart
testWidgets('paged: volume keys turn pages when enabled', (tester) async {
  await settings.update(
      const ReadingPrefs(paginated: true, volumePageKeys: true));
  await openArticle(tester, longId);

  await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
  await settle(tester);
  expect(find.textContaining(RegExp(r'^Page 2 / ')), findsOneWidget);

  await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
  await settle(tester);
  expect(find.textContaining(RegExp(r'^Page 1 / ')), findsOneWidget);
});

testWidgets('paged: volume keys do nothing when the setting is off',
    (tester) async {
  await settings.update(const ReadingPrefs(paginated: true));
  await openArticle(tester, longId);
  await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
  await settle(tester);
  expect(find.textContaining(RegExp(r'^Page 1 / ')), findsOneWidget);
});

testWidgets('paged: a native page event turns the page', (tester) async {
  await settings.update(
      const ReadingPrefs(paginated: true, volumePageKeys: true));
  await openArticle(tester, longId);

  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'einkreader/keys',
    const StandardMethodCodec()
        .encodeMethodCall(const MethodCall('page', 'next')),
    (_) {},
  );
  await settle(tester);
  expect(find.textContaining(RegExp(r'^Page 2 / ')), findsOneWidget);
});

testWidgets('paged: volume keys stop at the first and last page',
    (tester) async {
  await settings.update(
      const ReadingPrefs(paginated: true, volumePageKeys: true));
  await openArticle(tester, longId);

  await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
  await settle(tester);
  expect(find.textContaining(RegExp(r'^Page 1 / ')), findsOneWidget);

  final bar = find.textContaining(RegExp(r'^Page \d+ / \d+$'));
  final count = int.parse(RegExp(r'/ (\d+)')
      .firstMatch(tester.widget<Text>(bar).data!)!
      .group(1)!);
  for (var i = 1; i < count; i++) {
    await tester.tap(find.byTooltip('Next page'));
    await settle(tester);
  }
  await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
  await settle(tester);
  expect(find.text('Page $count / $count'), findsOneWidget);
});

testWidgets('paged: turning the setting off stops volume page keys',
    (tester) async {
  await settings.update(
      const ReadingPrefs(paginated: true, volumePageKeys: true));
  await openArticle(tester, longId);
  await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
  await settle(tester);
  expect(find.textContaining(RegExp(r'^Page 2 / ')), findsOneWidget);

  await settings.update(settings.prefs.value.copyWith(volumePageKeys: false));
  await settle(tester);
  await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
  await settle(tester);
  expect(find.textContaining(RegExp(r'^Page 2 / ')), findsOneWidget);
});
```

In the file's `setUp`, add `PageKeys.instance.debugReset();`.

- [ ] **Step 2: Run the tests and watch them fail**

Run: `flutter test test/reading_settings_test.dart --plain-name "volume"`
Expected: FAIL with `audioVolumeDown` not turning the page and `PageKeys` undefined.

- [ ] **Step 3: Create `PageKeys`**

```dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Page buttons some e-readers report as volume up/down.
///
/// Android's volume keys do not reliably reach Flutter, so `MainActivity`
/// intercepts them while an article asks for it and calls back here.
class PageKeys {
  PageKeys._() {
    _channel.setMethodCallHandler(_onCall);
  }

  static final instance = PageKeys._();

  static const _channel = MethodChannel('einkreader/keys');

  final _handlers = <void Function(bool next)>[];
  bool _active = false;
  bool _enabled = false;

  /// The reader is in paged mode with the setting on.
  void setActive(bool active) {
    _active = active;
    unawaited(_sync());
  }

  /// An article screen wants page events; the most recent one handles them.
  void attach(void Function(bool next) handler) {
    _handlers.add(handler);
    unawaited(_sync());
  }

  void detach(void Function(bool next) handler) {
    _handlers.remove(handler);
    unawaited(_sync());
  }

  Future<void> _sync() async {
    final enabled = _active && _handlers.isNotEmpty;
    if (enabled == _enabled) return;
    _enabled = enabled;
    try {
      await _channel.invokeMethod<void>('setEnabled', enabled);
    } on MissingPluginException {
      // Desktop and widget tests have no native side.
    }
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method == 'page' && _handlers.isNotEmpty) {
      _handlers.last(call.arguments == 'next');
    }
  }

  @visibleForTesting
  void debugReset() {
    _handlers.clear();
    _active = false;
    _enabled = false;
  }
}
```

- [ ] **Step 4: Wire it into `ArticleScreen`**

In `_ArticleScreenState`:

- Add `late final void Function(bool next) _pageKeyHandler = _onPageKey;`.
- Add `void _onPageKey(bool next) { if (_reading.paginated) _turnPage(next ? 1 : -1); }`.
- In `initState`, after `ReadingSettings.instance.load();`:
  ```dart
  PageKeys.instance.attach(_pageKeyHandler);
  PageKeys.instance.setActive(_reading.paginated && _reading.volumePageKeys);
  ```
- In `_onReadingPrefs`, before or after the existing `setState`:
  ```dart
  PageKeys.instance.setActive(_reading.paginated && _reading.volumePageKeys);
  ```
- In `dispose`, before `super.dispose()`:
  ```dart
  PageKeys.instance.detach(_pageKeyHandler);
  ```

In the `CallbackShortcuts` `bindings` map (currently built for `_reading.paginated`), add inside the paged branch, after the arrow keys:

```dart
if (_reading.volumePageKeys) ...{
  const SingleActivator(LogicalKeyboardKey.audioVolumeDown): () =>
      _turnPage(1),
  const SingleActivator(LogicalKeyboardKey.audioVolumeUp): () =>
      _turnPage(-1),
},
```

- [ ] **Step 5: Run the tests and make sure they pass**

Run: `flutter test test/reading_settings_test.dart`
Expected: PASS (all tests, including the existing paged ones).

- [ ] **Step 6: Commit**

```bash
git add lib/services/page_keys.dart lib/screens/article_screen.dart test/reading_settings_test.dart
git commit -m "Reader: volume keys turn pages when enabled"
```

---

### Task 4: Intercept volume keys on Android

**Files:**
- Modify: `android/app/src/main/kotlin/com/xdamman/einkreader/MainActivity.kt`
- Test: manual on the reader (no Android test infrastructure here)

**Interfaces:**
- Consumes: `einkreader/keys` with `setEnabled(bool)` from Task 3.
- Produces: `page` calls with `"next"`/`"prev"`, and volume keys consumed while enabled.

- [ ] **Step 1: Add the channel and key interception**

Add `import android.view.KeyEvent` and, in `MainActivity`:

```kotlin
private var pageKeysEnabled = false
private var keyChannel: MethodChannel? = null
```

In `configureFlutterEngine`, after the share channel setup:

```kotlin
keyChannel = MethodChannel(
    flutterEngine.dartExecutor.binaryMessenger, "einkreader/keys"
).apply {
    setMethodCallHandler { call, result ->
        when (call.method) {
            "setEnabled" -> {
                pageKeysEnabled = call.arguments as? Boolean ?: false
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
```

Add the override:

```kotlin
// Volume keys do not reliably reach Flutter on Android (flutter#71144).
// While a paged article asks for them, consume them here and hand them to
// Dart; otherwise let the system control the volume as usual.
override fun dispatchKeyEvent(event: KeyEvent): Boolean {
    val volume = event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN ||
        event.keyCode == KeyEvent.KEYCODE_VOLUME_UP
    if (pageKeysEnabled && volume) {
        if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
            keyChannel?.invokeMethod(
                "page",
                if (event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) "next" else "prev"
            )
        }
        return true
    }
    return super.dispatchKeyEvent(event)
}
```

- [ ] **Step 2: Analyze and compile**

Run: `flutter analyze`
Expected: no issues.

Run: `flutter build apk --flavor github --debug`
Expected: build succeeds (the Kotlin compiles).

- [ ] **Step 3: Verify on the reader**

Install the debug APK, then check:

1. Settings → Reading → paged mode + volume page keys on: the hardware page buttons turn pages, the volume does not change and no volume panel appears.
2. Same setting, scroll mode: volume keys still change the volume.
3. Feed and Settings screens: volume keys still change the volume.
4. First page: page-up does nothing. Last page: page-down does nothing. No wrap, no crash.
5. Hold a page button: one page turns, it does not race through pages.
6. Turn the switch off while reading: the next volume press changes the volume instead of turning the page.

- [ ] **Step 4: Commit**

```bash
git add android/app/src/main/kotlin/com/xdamman/einkreader/MainActivity.kt
git commit -m "Android: intercept volume keys as page keys while paged"
```

---

## Self-Review

- Spec coverage: preference, settings UI, native interception, Dart bridge, mapping, defaults, one-page-per-press, tests and manual checks all have a task.
- Names: `volumePageKeys` / `reading_volume_page_keys` / `PageKeys.instance` / `setEnabled` / `page` are consistent across tasks.
- Review Focus: each item is pinned to a test or a manual step above.
