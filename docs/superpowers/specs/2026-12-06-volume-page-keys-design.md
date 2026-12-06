# Volume buttons turn pages — design

**Date:** 2026-12-06
**Status:** approved

## Intent

Some e-ink readers turn their hardware page buttons into volume up/down key
events. In paged reading mode those buttons currently do nothing for the
reader (they change the volume). Make them turn pages, behind a setting, so
devices that use the volume keys for real volume keep working.

## Goals

- In paged reading mode, with the new setting on, volume down turns to the
  next page and volume up to the previous page.
- The behavior is optional and off by default.
- Outside a paged article (feeds, settings, dialogs) and when the setting is
  off, volume keys behave exactly as before.
- Works on the Android sideload build without relying on Flutter receiving
  volume keys.

Non-goals: scrolling a scroll-mode article with the volume keys; remapping
other hardware keys; iOS.

Anti-goal: a reader whose volume keys work normally should never lose volume
control because the app is installed.

## Constraints

- Android is the shipping platform (`flutter build apk --flavor github`).
- Flutter's Dart-side volume key delivery on Android is unreliable (the keys
  are often consumed by the system volume control, and only arrive after the
  Flutter view has keyboard focus; flutter/flutter#71144 is still open).
- The e-ink UI rules in `lib/theme.dart` apply; the settings control must stay
  black/white, 1px, no animation.

## Approaches

1. **Dart-only shortcuts** (add `audioVolumeUp/Down` to the existing
   `CallbackShortcuts`). Two lines, but per the Flutter issue above it cannot
   be depended on to fire on an e-reader, and it does nothing to stop the
   volume change. Rejected as the primary mechanism.
2. **Native interception in `MainActivity`** with a method channel to Dart.
   The activity sees the key before the system's volume handling, so it can
   consume it reliably and forward a page event. Chosen.
3. **Focus workaround** (briefly open the keyboard / juggle `FlutterView`
   focus so Dart starts receiving volume keys). Fragile, device-dependent, and
   can flash the IME. Rejected.

The Dart shortcut from approach 1 is kept as a harmless fallback for
keyboards and desktop, but native interception is what makes the feature work
on the reader.

## Design

### Preference

- `ReadingPrefs.volumePageKeys` (bool, default `false`), persisted as
  `reading_volume_page_keys` in `ReadingSettings`, included in `copyWith`,
  `==` and `hashCode`.
- The setting only takes effect together with `paginated`; turning paged mode
  off leaves the preference stored but disables the behavior.

### Settings UI

- In `ReadingSettingsPanel`, directly under the "Turn pages instead of
  scrolling" switch, show a second switch only while `prefs.paginated` is
  true:
  - title: "Volume buttons turn pages"
  - subtitle: "For e-readers whose page buttons send volume up/down. Volume
    down is next page; volume up is previous page."
- Persist on toggle like the other reading preferences.

### Android

- `MainActivity` gets a second `MethodChannel`: `einkreader/keys`.
  - `setEnabled(bool)` stores whether page keys are currently intercepted.
- Override `dispatchKeyEvent(KeyEvent)`:
  - if interception is enabled and the key is `KEYCODE_VOLUME_DOWN` or
    `KEYCODE_VOLUME_UP`, forward `page` with `"next"` / `"prev"` on the first
    `ACTION_DOWN` (`repeatCount == 0`), consume both down and up, and return
    `true`;
  - otherwise defer to `super`.
- One page per press; key repeats are ignored.

### Dart

- New `lib/services/page_keys.dart`: a small singleton over the
  `einkreader/keys` channel.
  - `attach(handler)` / `detach(handler)` track open article screens (a
    stack, so a pushed article becomes the one that handles the key and
    popping it hands control back).
  - `setActive(bool)` is called with
    `paginated && volumePageKeys`; it sends `setEnabled` to Android only
    when it changes.
  - The channel's `page` method invokes the most recently attached handler.
  - Missing plugin (tests, desktop) is ignored.
- `ArticleScreen`:
  - attaches in `initState`, detaches in `dispose`;
  - calls `setActive` on init and whenever reading prefs change;
  - the handler calls the existing `_turnPage(±1)`.
- Add `audioVolumeDown` (next) and `audioVolumeUp` (previous) to the existing
  `CallbackShortcuts` map only when paged mode **and** `volumePageKeys` are
  both on.

### Tests

- `ReadingSettings` round-trips the new preference.
- Settings panel shows the switch only with paged mode on; toggling it
  persists.
- With paged mode + the setting on, `audioVolumeDown` turns to page 2 and
  `audioVolumeUp` returns to page 1.
- With the setting off, or paged mode off, the same keys do not turn pages.
- The native side is verified manually on the reader; no Android test
  infrastructure exists in this repo.

## Left to the builder

- Exact wording of the subtitle within the intent above.
- Whether `setActive` should be debounced; it only matters if it is called
  during layout, so calling it from `initState`, `dispose` and the prefs
  listener is sufficient.
- Regenerating goldens if the settings screenshot changes (it should not:
  paged mode is off in the captured settings screen).
