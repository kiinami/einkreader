# Remove einkreader.app Proprietary Services — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Strip the app and repository of the einkreader.app public profile, website, feedback space, email inbox and their tooling, leaving a standalone local-first reader with RSS, X, Nostr, highlights, private notes and X/email sharing.

**Architecture:** Work surface-first: remove Feedback, then the profile/sharing UI, then the email/inbox stack, then migrate the database and delete dead tables. Finish with startup cleanup, repository/tooling removal, and regenerated goldens. Each task leaves `flutter analyze` and `flutter test` green.

**Tech Stack:** Flutter 3.44.2, Dart 3.7, sqflite, SharedPreferences, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-06-remove-proprietary-services-design.md`

## Global Constraints

- Flutter 3.44.2; `flutter analyze` and `flutter test` must pass at every commit.
- SQLite: bump `version` to 18, add an `oldVersion < 18` step, freeze old-step SQL, extend `test/migration_test.dart`.
- No app code or UI may call `einkreader.app`.
- Keep the e-ink rules in `lib/theme.dart` (pure B/W, 1px borders, no animations/ripples/shadows).
- Do not remove or renumber existing package ids (`com.xdamman.einkreader`, `com.xlcollective.einkreader`).
- Do not commit secrets, keystores or `key.properties`.
- Keep X/Twitter posting and the system email composer; private highlight notes stay.
- This release may break stored data. A v17 database must upgrade to v18 without crashing; re-homing or preserving removed-feature data is not required.

## Review Focus

- Upgrading from schema v17 must open cleanly, remove email sources/articles, drop the four removed-feature tables and leave only tweet outbox rows — covered in Task 4.
- Removed profile/feedback/email preferences (including the profile secret) must not linger after launch — covered in Task 5.
- The app-bar Feedback/Profile icons, Shared tab, Inbox chip, Email plugin and "Send feedback" menu must be gone — covered by negative widget tests in Tasks 1–3.
- Saving a private note and sharing by tweet/email must still work with no profile — covered in Task 2.
- The release workflow must no longer depend on `site/`, a changelog file or a site script — verified in Task 6.

---

### Task 1: Remove Feedback and the unreachable Nostr profile viewer

**Files:**
- Delete: `lib/screens/feedback_screen.dart`
- Delete: `lib/services/feedback_service.dart`
- Delete: `lib/screens/nostr_profile_screen.dart`
- Modify: `lib/screens/home_screen.dart`
- Modify: `lib/screens/article_screen.dart`
- Modify: `lib/services/nostr_service.dart` (remove `fetchProfiles`)
- Delete: `test/feedback_test.dart`
- Delete: `test/screenshots/feedback_shot_test.dart`
- Modify: `test/share_menu_test.dart`
- Modify: `test/more_from_feed_test.dart`
- Modify: `test/home_facets_test.dart`
- Modify: `test/screenshots/more_from_feed_shot_test.dart` (comment only)

**Interfaces:**
- Consumes: nothing.
- Produces: no `FeedbackService`, `FeedbackScreen`, `NostrProfileScreen`, `NostrProfileCache`, `NostrAvatar`, `nostrDisplayName`, or `openNostrProfile`. `NostrService.fetchProfile` and `searchProfiles` remain for Add source.

- [ ] **Step 1: Write the failing negative assertions**

In `test/share_menu_test.dart`, change the first test title to `the article menu holds text size, share and reprocess; no feedback`, change its item loop to `['Text size', 'Share', 'Reload']`, and add:

```dart
expect(find.text('Send feedback'), findsNothing);
```

In `test/more_from_feed_test.dart`, replace the feedback-link expectation with:

```dart
expect(find.textContaining('Leave a feedback'), findsNothing);
```

In `test/home_facets_test.dart`, inside `pumpHome` (after `settle`), add:

```dart
expect(find.byTooltip('Feedback'), findsNothing);
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/share_menu_test.dart test/more_from_feed_test.dart test/home_facets_test.dart`
Expected: FAIL — "Send feedback"/"Leave a feedback"/Feedback tooltip still found.

- [ ] **Step 3: Remove the feedback and Nostr-profile code**

- Delete the three files listed above.
- `lib/screens/home_screen.dart`: drop the `feedback_service.dart` and `feedback_screen.dart` imports; remove the `FeedbackService().refreshNotifications()` line in the progress listener; remove the `FeedbackService().unseenByThread()` and launch-refresh calls in `initState`; remove the whole Feedback `ValueListenableBuilder`/`IconButton` block in the app bar.
- `lib/screens/article_screen.dart`: drop `dart:ui`, `flutter/rendering.dart`, `feedback_screen.dart` imports and `_feedbackTap`/`_screenKey` fields and their `dispose`; remove the `Send feedback` `PopupMenuItem`; remove `_feedbackLine(article)` from `_articleEnd`; delete `_feedbackLine` and `_leaveFeedback`; remove the `RepaintBoundary(key: _screenKey, child: ...)` wrapper around the Scaffold (keep the Scaffold itself).
- `lib/services/nostr_service.dart`: delete `fetchProfiles`; keep `fetchProfile`, `searchProfiles`, `resolveNip05`, note/long-read/bookmark/like queries, and relay settings.
- Run `flutter analyze` and fix any now-unused imports.

- [ ] **Step 4: Delete the obsolete tests and run the changed ones**

Delete `test/feedback_test.dart` and `test/screenshots/feedback_shot_test.dart`.
Run: `flutter test test/share_menu_test.dart test/more_from_feed_test.dart test/home_facets_test.dart`
Expected: PASS.

- [ ] **Step 5: Run the full suite and commit**

Run: `flutter analyze && flutter test`
Expected: PASS.

```bash
git add -A lib test docs/superpowers
git commit -m "Remove in-app feedback and the dead Nostr profile viewer"
```

---

### Task 2: Remove the public profile, profile switching and Shared tab

**Files:**
- Delete: `lib/screens/profile_screen.dart`
- Delete: `lib/widgets/profile_switcher.dart`
- Delete: `lib/widgets/shared_list.dart`
- Modify: `lib/screens/home_screen.dart`
- Modify: `lib/screens/settings_screen.dart`
- Modify: `lib/widgets/share_note_dialog.dart`
- Modify: `lib/models.dart` (remove `Highlight.shared`; keep `Share`/`Contact`)
- Delete: `test/profile_test.dart`
- Delete: `test/multi_profile_test.dart`
- Replace: `test/pipeline_share_test.dart` with a slimmed test of the live
  cases
- Delete: `test/screenshots/profile_shot_test.dart`
- Modify: `test/home_facets_test.dart`
- Modify: `test/reading_settings_test.dart`
- Modify: `test/note_draft_test.dart`
- Modify: `test/share_menu_test.dart`

**Interfaces:**
- Consumes: Task 1's removed feedback surface.
- Produces: `ShareNoteDialog` keeps `open(...)`/`openAll(...)`; its channels are `_toTwitter` plus the immediate "Compose an email…" action. `Highlight` no longer has `shared`. `Share`/`Contact` and `ProfileService` remain temporarily because the email stack still uses `ProfileService`; Task 3 deletes them.

- [ ] **Step 1: Write the failing negative assertions**

In `test/home_facets_test.dart`, add after the existing `expect` in the Read-tab test:

```dart
expect(find.text('Shared'), findsNothing);
expect(find.byTooltip('Profile'), findsNothing);
```

In `test/reading_settings_test.dart`, replace the About test with:

```dart
testWidgets('About shows the version, with no external service links',
    (tester) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      theme: buildEinkTheme(), home: const SettingsScreen()));
  await settle(tester);
  await tester.tap(find.text('About'));
  await settle(tester);
  expect(find.textContaining('Version'), findsWidgets);
  expect(find.text('einkreader.app'), findsNothing);
  expect(find.text('Privacy policy'), findsNothing);
  expect(find.textContaining('Contact:'), findsNothing);
});
```

In `test/note_draft_test.dart`, after `openNote(tester)`, add:

```dart
expect(find.textContaining('Your profile'), findsNothing);
expect(find.text('Create your public profile'), findsNothing);
```

In `test/share_menu_test.dart`, after the dialog opens, add:

```dart
expect(find.text('Your profile'), findsNothing);
expect(find.text('Create your public profile'), findsNothing);
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/home_facets_test.dart test/reading_settings_test.dart test/note_draft_test.dart test/share_menu_test.dart`
Expected: FAIL — Shared tab, Profile tooltip, external About links and the profile channel are still present.

- [ ] **Step 3: Remove the profile UI and sharing-to-profile**

- Delete `profile_screen.dart`, `profile_switcher.dart`, `shared_list.dart`.
- `lib/screens/home_screen.dart`: remove `shared` from `_HomeTab`; remove `_shares`, `_db.getShares()`, the `_HomeTab.shared` case, `shared_list.dart`/`profile_switcher.dart`/`profile_screen.dart` imports, and the entire Profile app-bar `GestureDetector`/`IconButton` block. Keep the Search, Outbox, Sync and Settings icons.
- `lib/screens/settings_screen.dart`: remove the `profiles` enum value, `_mainSections` entry, switch case, `_profilesSection`, its imports of `profile_service.dart`/`profile_switcher.dart`, and the `contactEmail`/`link(...)`/external About links. Keep the description and `Version …` text.
- `lib/widgets/share_note_dialog.dart`: remove `profile_screen.dart`/`profile_service.dart` imports, `_hasProfile`, `_profileUrl`, `_toProfile`, `_kLastProfile`, `_toProfile` checks, the profile `_checkRow`/Create-profile card, `_record`, `_ensurePublished`, profile branches in `_save`/`_shareInBackground`, and the quote-link logic in `_copyLink`; make `_copyLink` always copy `article.shareUrl`. Keep `_db` for `updateHighlightComment`, keep the Tweet check row and the "Compose an email…" action.
- `lib/models.dart`: remove `shared` from `Highlight`'s constructor, field, `toMap`, and `fromMap`. Keep `Share` and `Contact` for now.
- Delete `test/profile_test.dart`, `test/multi_profile_test.dart` and `test/screenshots/profile_shot_test.dart`. Replace `test/pipeline_share_test.dart` with a slimmed test of the live share cases. Keep `test/profile_storage_test.dart` (it still compiles until Task 3 removes `ProfileService`).
- Run `flutter analyze` and remove now-unused imports.

- [ ] **Step 4: Run the changed tests**

Run: `flutter test test/home_facets_test.dart test/reading_settings_test.dart test/note_draft_test.dart test/share_menu_test.dart test/profile_storage_test.dart`
Expected: PASS.

- [ ] **Step 5: Run the full suite and commit**

Run: `flutter analyze && flutter test`
Expected: PASS.

```bash
git add -A lib test
git commit -m "Remove the public profile, profile switching and Shared tab"
```

---

### Task 3: Remove the email inbox, Email plugin and `ProfileService`

**Files:**
- Delete: `lib/services/profile_service.dart`
- Delete: `lib/widgets/inbox_header.dart`
- Modify: `lib/screens/home_screen.dart`
- Modify: `lib/screens/settings_screen.dart`
- Modify: `lib/screens/sources_screen.dart`
- Modify: `lib/services/plugin_service.dart`
- Modify: `lib/services/sync_service.dart`
- Modify: `lib/services/outbox_service.dart`
- Modify: `lib/services/nostr_service.dart` (remove `publish`, `fetchHighlightEvents`)
- Modify: `lib/models.dart` (remove `Share`, `Contact`, `SourceType.email`)
- Modify: `lib/db/app_database.dart` (remove `ensureEmailSource`, share/contact/import helpers, email image-retention clause)
- Delete: `test/email_inbox_test.dart`
- Delete: `test/inbox_ui_test.dart`
- Delete: `test/profile_storage_test.dart`
- Modify: `test/relay_settings_test.dart`
- Modify: `test/migration_test.dart` (drop the Contact/Share assertions)
- Modify: `test/reading_settings_test.dart`
- Modify: `test/home_facets_test.dart`
- Modify: `test/image_retention_test.dart` (test title only)

**Interfaces:**
- Consumes: Task 2's profile-free sharing UI.
- Produces: `SourceType` has no `email`; `PluginService` exposes Twitter only; `OutboxService` handles tweets only; `NostrService` has no `publish`/`fetchHighlightEvents`.

- [ ] **Step 1: Write the failing assertions**

In `test/reading_settings_test.dart`, add:

```dart
testWidgets('Plugins offers X only; the Email plugin is gone',
    (tester) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      theme: buildEinkTheme(), home: const SettingsScreen()));
  await settle(tester);
  await tester.tap(find.text('Plugins'));
  await settle(tester);
  expect(find.text('@ Twitter'), findsOneWidget);
  expect(find.text('✉ Email'), findsNothing);
});
```

In `test/home_facets_test.dart`, inside `pumpHome` (after `settle`), add:

```dart
expect(find.text('Inbox'), findsNothing);
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/reading_settings_test.dart test/home_facets_test.dart`
Expected: FAIL — the Email plugin card and the Inbox chip still appear.

- [ ] **Step 3: Remove the email stack**

- `lib/screens/home_screen.dart`: remove `_requestsAuthor`, `_inboxSourceId`, `_hasSomethingToSync`'s inbox input, `ensureEmailSource`/`emailActive` in `_load`, all `isInbox`/Inbox chip/sender/request code, `InboxHeader`, `SyncService.emailRequests`, and the `inbox` field on `_SourceFilter`. `_hasSomethingToSync` becomes `sources.any((s) => s.type != SourceType.savedLinks)`.
- `lib/screens/settings_screen.dart`: remove `_emailPluginOn`, its `_load` read, and the `✉ Email` `_PluginCard`; keep the Twitter card.
- `lib/services/plugin_service.dart`: keep only Twitter (`twitterOn`, `setTwitterOn`, `twitterActive`). Delete all email members.
- `lib/services/sync_service.dart`: delete `EmailRequest`, `emailRequests`, the `_fetchInboxEmails()` call in `syncAll`, `_fetchInboxEmails`, `acceptEmailRequest`, `deleteEmailRequest`, `_ackInbox`, `_ingestEmail`, `emailNote`, the `SourceType.email` switch case, the `SourceType.email` clauses in `_keepsImages` and the article-title replacement, and the `profile_service.dart`/`plugin_service.dart` imports if now unused.
- `lib/screens/sources_screen.dart`: remove the `SourceType.email` icon case, the Inbox-first ordering and `removeWhere`, and the "built-in Inbox can't be removed" branch (keep Folder/other built-in behavior as-is if it references only Saved Links).
- `lib/models.dart`: remove the `email` enum value and its label; delete the `Share` and `Contact` classes.
- `lib/db/app_database.dart`: delete `ensureEmailSource`; remove `'email'` from the `articlesWithStoredImages` `keep` clause; delete `getShares`, `insertShare`, `setProfileShareRef`, `profileShareRef`, `getContacts`, `insertContact`, `deleteContact`, `getSourcesOf` and `importProfileData`.
- `lib/services/outbox_service.dart`: delete `debugNostrPublish`, `debugEmailSend`, `_publishNostr`, `_sendEmail`, `enqueueNostrEvent`, `enqueueEmailShare`, and the `nostr`/`email` branches in `flush`; keep tweet queuing/flush/retry.
- `lib/services/nostr_service.dart`: delete `publish` and `_publishTo`; delete `fetchHighlightEvents`.
- `lib/screens/home_screen.dart` `_showOutbox`: show the tweet icon for every item (remove the `kind == 'nostr'` icon branch and the `kind != 'email'` filter).
- Delete `lib/services/profile_service.dart` and `lib/widgets/inbox_header.dart`; delete `test/email_inbox_test.dart`, `test/inbox_ui_test.dart` and `test/profile_storage_test.dart`.
- `test/relay_settings_test.dart`: delete the `outbox carries nostr events` test and the `profile_service.dart` import/fixtures.
- `test/migration_test.dart`: remove the `insertContact` and `insertShare`/`getShares` assertions; keep the outbox and profile-scoping checks.
- `test/image_retention_test.dart`: rename `inbox articles keep their images…` to `saved links keep their images…` (the source is already `SourceType.savedLinks`).
- Run `flutter analyze` and remove unused imports.

- [ ] **Step 4: Run the changed tests**

Run: `flutter test test/reading_settings_test.dart test/home_facets_test.dart test/relay_settings_test.dart test/image_retention_test.dart test/migration_test.dart`
Expected: PASS.

- [ ] **Step 5: Run the full suite and commit**

Run: `flutter analyze && flutter test`
Expected: PASS.

```bash
git add -A lib test
git commit -m "Remove the email inbox, Email plugin and profile service"
```

---

### Task 4: Migrate to schema v18 and clear removed-feature data

**Files:**
- Modify: `lib/db/app_database.dart`
- Modify: `test/migration_test.dart`
- Modify: `lib/services/outbox_service.dart` (comments/imports only)

**Interfaces:**
- Consumes: Tasks 1–3 removed every runtime user of `shares`, `contacts`, `nostr_events` and `nostr_profiles`.
- Produces: `AppDatabase` version 18; a v17→v18 upgrade that deletes email sources/articles, drops the four tables and keeps only tweet outbox rows. Data preservation across this upgrade is explicitly not required.

- [ ] **Step 1: Write the failing v18 migration test**

Add a `_v17Db(Directory dir)` helper to `test/migration_test.dart` that opens a DB at `version: 17` with this minimal frozen schema (only the columns the migration and assertions touch):

```sql
CREATE TABLE sources (id INTEGER PRIMARY KEY AUTOINCREMENT, type TEXT NOT NULL,
  title TEXT NOT NULL, url TEXT NOT NULL, description TEXT, folder_id INTEGER,
  profile_id TEXT NOT NULL DEFAULT 'default', created_at INTEGER NOT NULL,
  UNIQUE(type, url, profile_id));
CREATE TABLE articles (id INTEGER PRIMARY KEY AUTOINCREMENT, source_id INTEGER NOT NULL,
  guid TEXT NOT NULL, title TEXT NOT NULL, content_markdown TEXT,
  fetched INTEGER NOT NULL DEFAULT 0, read INTEGER NOT NULL DEFAULT 0,
  read_later INTEGER NOT NULL DEFAULT 0, favorite INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL);
CREATE TABLE highlights (id INTEGER PRIMARY KEY AUTOINCREMENT, article_id INTEGER NOT NULL,
  text TEXT NOT NULL, comment TEXT, shared INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL);
CREATE TABLE outbox (id INTEGER PRIMARY KEY AUTOINCREMENT,
  kind TEXT NOT NULL DEFAULT 'tweet', text TEXT NOT NULL, quote_tweet_id TEXT,
  payload TEXT, created_at INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
  last_error TEXT, held INTEGER NOT NULL DEFAULT 0);
CREATE TABLE shares (id INTEGER PRIMARY KEY AUTOINCREMENT, highlight_id INTEGER NOT NULL,
  medium TEXT NOT NULL, recipient TEXT, ref TEXT, created_at INTEGER NOT NULL);
CREATE TABLE contacts (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
  channel TEXT NOT NULL DEFAULT 'email', address TEXT NOT NULL, created_at INTEGER NOT NULL);
CREATE TABLE nostr_events (id TEXT PRIMARY KEY, kind INTEGER NOT NULL,
  pubkey TEXT NOT NULL, created_at INTEGER NOT NULL, json TEXT NOT NULL);
CREATE TABLE nostr_profiles (pubkey TEXT PRIMARY KEY, json TEXT NOT NULL,
  fetched_at INTEGER NOT NULL);
```

Insert: an RSS source `(1, 'rss','RSS','https://rss')` with article `1` and highlight `1`; an email source `(2, 'email','Inbox','local:email')` with article `2` and highlight `2`; a row in each of `shares`, `contacts`, `nostr_events`, `nostr_profiles`; outbox rows `kind='tweet'` and `kind='nostr'`. Close, then trigger the upgrade and reopen raw:

```dart
final app = AppDatabase.instance;
await app.debugReset();
app.debugDatabasePath = path;
await app.database; // runs v17 -> v18
await app.close();
final db = await databaseFactory.openDatabase(path);
```

Assert:

```dart
expect((await db.query('sources', where: "type = 'email'")), isEmpty);
expect(
    await db.query('articles',
        where: 'source_id IN (SELECT id FROM sources WHERE type = ?)', ['email']),
    isEmpty);
final rss = await db.query('sources', where: "type = 'rss'");
expect(rss, hasLength(1), reason: 'unrelated library data may stay');
for (final table in ['shares', 'contacts', 'nostr_events', 'nostr_profiles']) {
  final info = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name=?", [table]);
  expect(info, isEmpty, reason: '$table should be dropped');
}
final outbox = await db.query('outbox');
expect(outbox.map((r) => r['kind']), ['tweet']);
```

- [ ] **Step 2: Run the migration test to verify it fails**

Run: `flutter test test/migration_test.dart`
Expected: FAIL — the email source or dropped tables are still present.

- [ ] **Step 3: Implement the v18 migration**

In `lib/db/app_database.dart`:

- Bump `version:` from 17 to 18.
- Add `if (oldVersion < 18)` after the v17 step. Use literal SQL only (no live constants):

```dart
// The inbox is gone: drop its articles, then its source.
await db.execute('''
  DELETE FROM articles
  WHERE source_id IN (SELECT id FROM sources WHERE type = 'email')
''');
await db.execute("DELETE FROM sources WHERE type = 'email'");
await db.execute('DROP TABLE IF EXISTS shares');
await db.execute('DROP TABLE IF EXISTS contacts');
await db.execute('DROP TABLE IF EXISTS nostr_events');
await db.execute('DROP TABLE IF EXISTS nostr_profiles');
await db.execute("DELETE FROM outbox WHERE kind <> 'tweet'");
```

- Inline frozen copies of the `contacts`/`shares` SQL in the `oldVersion < 11` step and the `nostr_events`/`nostr_profiles` SQL in `oldVersion < 14` (AGENTS.md forbids referencing live constants from old steps).
- Remove `_createContactsSql`, `_createSharesSql`, `_createNostrEventsSql`, `_createNostrProfilesSql` and their calls from `_onCreate`.
- Delete `saveNostrEvents`, `nostrEvents`, `saveNostrProfiles`, `nostrProfiles`, and any cache-clearing lines referencing those tables.
- Run `flutter analyze`.

- [ ] **Step 4: Run the migration test**

Run: `flutter test test/migration_test.dart`
Expected: PASS, including the existing v7/v8 upgrade cases.

- [ ] **Step 5: Run the full suite and commit**

Run: `flutter analyze && flutter test`
Expected: PASS.

```bash
git add -A lib test
git commit -m "Migrate to schema 18 and drop the removed feature tables"
```

---

### Task 5: Scrub removed-feature preferences

**Files:**
- Create: `lib/services/legacy_cleanup.dart`
- Modify: `lib/main.dart`
- Modify: `pubspec.yaml` (remove `bip340`)
- Create: `test/legacy_cleanup_test.dart`

**Interfaces:**
- Consumes: Task 4's schema cleanup.
- Produces: `LegacyCleanup.run() -> Future<void>` removes obsolete preferences; `main()` calls it before `runApp`. `AppDatabase.activeProfile` stays at its default `'default'`.

- [ ] **Step 1: Write the failing cleanup test**

```dart
import 'package:einkreader/services/legacy_cleanup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('removes profile/feedback/email prefs and keeps unrelated ones',
      () async {
    SharedPreferences.setMockInitialValues({
      'profile_secret_key': 'a' * 64,
      'profile_secret_key#p2': 'b' * 64,
      'profile_name': 'Xavier',
      'profile_username': 'xavier',
      'active_profile_id': 'p2',
      'previous_profile_id': 'default',
      'feedback_seen_baseline': '1',
      'feedback_synced_at': '2',
      'plugin_email_on': true,
      'share_last_profile': true,
      'nostr_npub': 'npub1x',
    });

    await LegacyCleanup.run();

    final prefs = await SharedPreferences.getInstance();
    for (final key in [
      'profile_secret_key', 'profile_secret_key#p2', 'profile_name',
      'profile_username', 'active_profile_id', 'previous_profile_id',
      'feedback_seen_baseline', 'feedback_synced_at', 'plugin_email_on',
      'share_last_profile',
    ]) {
      expect(prefs.get(key), isNull, reason: '$key should be removed');
    }
    expect(prefs.getString('nostr_npub'), 'npub1x');
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `flutter test test/legacy_cleanup_test.dart`
Expected: FAIL — `legacy_cleanup.dart` does not exist.

- [ ] **Step 3: Implement `LegacyCleanup` and wire startup**

```dart
class LegacyCleanup {
  LegacyCleanup._();

  /// Removes preferences belonging to the deleted profile, feedback and
  /// email-inbox features.
  static Future<void> run() async {
    final prefs = await SharedPreferences.getInstance();
    final obsolete = prefs.getKeys().where((key) =>
        key.startsWith('profile_') ||
        key.startsWith('feedback_') ||
        key == 'active_profile_id' ||
        key == 'previous_profile_id' ||
        key == 'plugin_email_on' ||
        key == 'share_last_profile');
    for (final key in obsolete.toList()) {
      await prefs.remove(key);
    }
  }
}
```

In `lib/main.dart`, after `ReadingSettings.instance.load()` and before `runApp`:

```dart
await LegacyCleanup.run();
```

Add the `services/legacy_cleanup.dart` import. Remove `bip340: ^0.3.1` from `pubspec.yaml`, run `flutter pub get`, and confirm no `bip340` imports remain.

- [ ] **Step 4: Run the test and the suite**

Run: `flutter test test/legacy_cleanup_test.dart`
Expected: PASS.

Run: `flutter analyze && flutter test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A lib test pubspec.yaml pubspec.lock
git commit -m "Scrub removed-feature preferences"
```

---

### Task 6: Delete the website/infra and rework release docs and tooling

**Files:**
- Delete: `site/` (entire directory)
- Delete: `infra/` (entire directory)
- Delete: `tool/release_notes.py`
- Delete: `tool/nostr_release_note.py`
- Delete: `tool/make_demo_video.sh`
- Delete: `test/screenshots/demo_video_test.dart`
- Move: `site/public/brand/icon-square-512.png` → `store/brand/icon-square-512.png`
- Move: `site/public/brand/play-feature-graphic.png` → `store/brand/play-feature-graphic.png`
- Modify: `tool/store_assets.py`
- Create: `PRIVACY.md`
- Modify: `lib/services/update_service.dart`
- Modify: `lib/services/archive_store.dart`
- Modify: `lib/services/sync_service.dart` (User-Agent only)
- Modify: `.github/workflows/release.yml`
- Modify: `README.md`
- Modify: `AGENTS.md`
- Modify: `store/README.md`
- Modify: `store/listing.md`
- Modify: `docs/android-release.md`
- Modify: `test/update_version_test.dart`

**Interfaces:**
- Consumes: everything above.
- Produces: `UpdateService.repo == 'kiinami/einkreader'`; a tag build with no changelog check; GitHub-generated release notes.

- [ ] **Step 1: Write the failing fork-repo test**

In `test/update_version_test.dart`, add:

```dart
test('self-update points at this fork', () {
  expect(UpdateService.repo, 'kiinami/einkreader');
});
```

Run: `flutter test test/update_version_test.dart`
Expected: FAIL — repo is still `xdamman/einkreader`.

- [ ] **Step 2: Move the brand sources and delete the web/infra/tooling**

`AGENTS.md` is untracked in this checkout. Update its contents in Step 3 so the
working tree is consistent, but leave it unstaged — the commit below omits it.

```bash
mkdir -p store/brand
git mv site/public/brand/icon-square-512.png store/brand/
git mv site/public/brand/play-feature-graphic.png store/brand/
git rm -r site infra
git rm tool/release_notes.py tool/nostr_release_note.py tool/make_demo_video.sh
git rm test/screenshots/demo_video_test.dart
```

- [ ] **Step 3: Update the fork, tooling and release workflow**

- `lib/services/update_service.dart`: `static const repo = 'kiinami/einkreader';`.
- `lib/services/archive_store.dart` and `lib/services/sync_service.dart`: change both User-Agent URLs to `https://github.com/kiinami/einkreader`.
- `tool/store_assets.py`: `BRAND = ROOT / "store/brand"`; replace the `build-brand.mjs` line with a note that the two source PNGs live in `store/brand/`.
- `.github/workflows/release.yml`: delete the `Check the changelog has this version` step and its comment; delete the `Write release notes` step; replace `body_path: dist/notes.md` with `generate_release_notes: true` on `softprops/action-gh-release@v2`. Keep the APK/AAB builds, signing checks, permission checks and artifact upload.
- `docs/android-release.md`: replace `xdamman/einkreader` in the release-URL curl and `gh secret set … --repo` commands with `kiinami/einkreader`.
- `README.md`: replace the download link with `https://github.com/kiinami/einkreader/releases/latest`; remove any `site/`/infra references; keep build and test instructions.
- `AGENTS.md`: replace the intro with the app-only description; delete the `site/` commands, changelog requirements, `build:changelog`, `release_notes.py` and site tests; state that a release is a separate `<version>: <title>` commit with only the `pubspec.yaml` bump, then `git tag vX.Y.Z`.
- `store/README.md`: remove the delete-account row and the Nostr release-note step; set the privacy policy to `https://github.com/kiinami/einkreader/blob/main/PRIVACY.md`; remove profile/email/feedback claims.
- `store/listing.md`: remove the public-profile paragraph, `@einkreader.app` bullet, feedback sentence, account-deletion section, and profile/email/photos/feedback rows from data safety. Change the pipeline line to `Feed → To Read → Read → Highlights`. Set website and privacy URL to the fork's GitHub URL and replace the personal contact with a clear placeholder for the fork owner.
- Create `PRIVACY.md`: no accounts, no analytics, local-only library; network only to user-added feeds, X with the user's sign-in, and configured Nostr relays; user-initiated X/email shares; no server-side storage; contact via the repository issues.

- [ ] **Step 4: Run the fork test and inspect for leftovers**

Run: `flutter test test/update_version_test.dart`
Expected: PASS.

Run: `rg -n "einkreader\\.app|github\\.com/xdamman/einkreader|site/|infra/" lib tool .github README.md AGENTS.md store docs --glob '!docs/superpowers/**'`
Expected: no matches (package ids like `com.xdamman.einkreader` are allowed if the pattern is narrowed).

- [ ] **Step 5: Full suite and commit**

Run: `flutter analyze && flutter test`
Expected: PASS.

```bash
git add -A lib tool .github README.md store docs test PRIVACY.md site infra
git commit -m "Delete the website and infra; point releases at this fork"
```

---

### Task 7: Regenerate goldens and verify the removal end to end

**Files:**
- Delete: `test/screenshots/goldens/feedback_*.png`
- Delete: `test/screenshots/goldens/profile_tablet.png`
- Modify/regenerate: the remaining `test/screenshots/goldens/*.png` that changed
- Copy: regenerated goldens to `docs/screenshots/` where names match
- Regenerate: `store/screenshots/` via `tool/store_assets.py`

**Interfaces:**
- Consumes: all previous tasks.
- Produces: committed golden/screenshot PNGs matching the profile-free, feedback-free, inbox-free UI.

- [ ] **Step 1: Delete obsolete goldens**

```bash
git rm test/screenshots/goldens/feedback_*.png test/screenshots/goldens/profile_tablet.png
```

- [ ] **Step 2: Regenerate the goldens**

Run:

```bash
flutter test test/screenshots/screenshot_test.dart \
  --update-goldens --dart-define=screenshots=true
flutter test test/screenshots/more_from_feed_shot_test.dart \
  --update-goldens --dart-define=screenshots=true
flutter test test/screenshots/note_draft_shot_test.dart \
  --update-goldens --dart-define=screenshots=true
flutter test test/screenshots/source_chip_shot_test.dart \
  --update-goldens --dart-define=screenshots=true
flutter test test/screenshots/paged_shot_test.dart \
  --update-goldens --dart-define=screenshots=true
flutter test test/screenshots/ftue_shot_test.dart \
  --update-goldens --dart-define=screenshots=true
flutter test test/screenshots/data_uri_images_shot_test.dart \
  --update-goldens --dart-define=screenshots=true
flutter test test/screenshots/quote_fallback_shot_test.dart \
  --update-goldens --dart-define=screenshots=true
```

Expected: PASS with updated PNGs.

- [ ] **Step 3: Refresh the README and Play screenshots**

Copy the regenerated `test/screenshots/goldens/{home_phone,home_tablet,reader_phone,reader_tablet,highlights_tablet,read_tablet,settings_tablet,sources_tablet,to_read_tablet,add_source_tablet}.png` over the matching files in `docs/screenshots/`. Then run:

```bash
python3 tool/store_assets.py
```

Expected: `icon_512.png`, `feature_graphic.png` and `store/screenshots/**` refresh.

- [ ] **Step 3b: Apply the carried documentation/comment polish**

- `PRIVACY.md`: qualify that with the sideload build's user-chosen archive folder, removing the app does not necessarily delete those files; add the GitHub update check to the list of network contacts.
- `docs/android-release.md`: add a note that `EXPECTED_CERT_SHA256` / `EXPECTED_UPLOAD_SHA256` in `.github/workflows/release.yml` must be replaced (or moved to repo variables) when the fork uses its own signing keys.
- `lib/services/nostr_service.dart`: remove the stale "see `_publishTo`" comment.
- `lib/screens/article_screen.dart`: remove the "each on the profile" comment.
- `.gitignore`: delete the now-unused `test/screenshots/demo/` line.
- `store/listing.md`: remove the upstream-era "rejected 0.6.10" note.

- [ ] **Step 4: Run the complete verification**

```bash
flutter pub get
flutter analyze
flutter test
```

Expected: PASS.

```bash
rg -n "einkreader\\.app|ProfileService|FeedbackService|SourceType\\.email|ensureEmailSource|SharedList|ProfileScreen|FeedbackScreen" lib test
```

Expected: no live matches outside historical migration comments (the single
hit is the `findsNothing` assertion in `test/reading_settings_test.dart`).

```bash
rg -n "site/|infra/" . --glob '!docs/superpowers/**' --glob '!.git/**' --glob '!build/**'
```

Expected: no tracked `site/`/`infra/` paths. The grep only matches incidental
substrings: a feed URL in `lib/services/suggested_sources.dart` and the word
"website/domain" in an `add_source_screen.dart` comment.

- [ ] **Step 5: Commit**

```bash
git add -A lib test docs store .gitignore PRIVACY.md .github
git commit -m "Regenerate screenshots and polish the removed-feature docs"
```
