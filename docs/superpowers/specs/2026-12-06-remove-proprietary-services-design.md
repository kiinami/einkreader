# Remove the einkreader.app profile, web and feedback

## Intent

This fork should be a standalone, local-first reader with no dependency on
the maintainer's hosted einkreader.app services. The public profile and
NIP-05 address, the website, the feedback space, the @einkreader.app email
inbox, and all the code, infra and release tooling that supports them are
removed. Reading (RSS, X/Twitter, Nostr), offline storage, highlights,
private notes, and generic outbound sharing (X and the system email
composer) stay.

## Goals

- No app code or UI calls `einkreader.app` (registration, NIP-05, public
  page, quote permalinks, account deletion, inbox, send-share).
- Delete `site/` and `infra/` from the repository.
- Remove the Feedback screen and its entry points: home app-bar icon,
  article menu item and end-of-article link, feedback section on Nostr
  profiles, feedback notifications and local cache.
- Remove multi-profile switching, the public-profile screen, publishing
  highlights/notes to Nostr, the Shared tab, and share-history recording.
- Keep X posting and the system email composer, plus private notes and
  highlight sharing through those channels.
- Existing RSS/X/Nostr data is kept when possible, but this is an
  explicitly breaking release: the only hard requirement is that an old
  v17 database still opens and the removed-feature data is cleared.
- The release workflow keeps building both flavors without `site/`, and
  self-update/download links point at this fork, not upstream.

## Non-goals

- Rebranding the app, package ids, app icon or "einkreader" name.
- Removing X/Twitter reading or posting, or Nostr reading/following/relay
  settings.
- Removing generic email sharing through the OS share sheet.
- Replacing the removed public profile with another hosted service.

## Anti-goals

- A v17 database that fails to open or upgrade cleanly.
- A release that silently loses its release notes.
- Any remaining runtime call to `einkreader.app`.

## Constraints

- Flutter 3.44.2; `flutter analyze` and `flutter test` are the CI gate.
- SQLite schema changes follow `AGENTS.md`: bump `version`, add an
  `oldVersion < N` step, never reuse a live table-creation constant in an
  old step, extend `test/migration_test.dart`.
- Keep the e-ink visual rules in `lib/theme.dart`.
- No secrets or key material committed.
- This one release may break users' stored data. Do not spend extra
  migration complexity re-homing or preserving data from removed features;
  the database still has to upgrade without crashing.

## Approaches considered

1. **Hide the UI, keep the services.** Least code churn, but the app still
   holds profile secrets and calls einkreader.app. Rejected: does not meet
   "remove everything".
2. **Clean cut with a safe data migration.** Delete the features and their
   tests/tooling, migrate old databases, keep generic sharing. Chosen.
3. **Reader-only rebuild.** Also drops X/Nostr reading and all sharing.
   Rejected: the request scoped removal to the proprietary services.

## Design

### 1. User-facing app

- **Home (`lib/screens/home_screen.dart`)**: tabs become Feed, To Read,
  Read, Highlights, Debug. Remove the Shared tab, its data load and the
  `SharedList` widget. Remove the Feedback and Profile app-bar icons and
  their sync hooks. Keep search, outbox (tweets now), sync and settings.
  Remove the built-in Inbox chip, sender filters, `InboxHeader`, and the
  email-specific sync/CTA logic.
- **Settings (`lib/screens/settings_screen.dart`)**: remove the Profiles
  section and profile switcher. Keep Plugins but only the Twitter card
  (delete Email). About keeps the app description and version, with no
  external einkreader.app/changelog/privacy/contact links.
- **Article (`lib/screens/article_screen.dart`)**: remove "Send feedback",
  the end-of-article feedback line, tap recognizer, screenshot capture and
  `_screenKey`/`dart:ui` if only used for feedback. Keep the share menu,
  highlight notes and sharing.
- **Share dialog (`lib/widgets/share_note_dialog.dart`)**: remove the
  profile channel, profile URL, "Create profile" card, publish calls and
  Share-history recording. Channels are the tweet and "Compose an email"
  action. Notes stay private unless shared.
- **Nostr profiles**: delete `lib/screens/nostr_profile_screen.dart`
  entirely. Its only entry point was the Feedback screen, so after that
  removal the whole screen, `NostrProfileCache`, `NostrAvatar`,
  `nostrDisplayName` and the cached `nostr_profiles` table would be
  unreachable. Nostr reading and following stay (Add source, relay
  settings, notes/long reads); `NostrService.fetchProfile` and
  `searchProfiles` stay for the follow flow, and the unused
  `fetchProfiles`/`fetchHighlightEvents` are removed.
- **Sources/sync**: remove the built-in Email/Inbox source, its icon,
  listing, sender-request UI, and the `SourceType.email` branch. Keep RSS,
  X, Nostr and Saved Links.

### 2. Services and models

- Delete `lib/services/profile_service.dart`, `lib/services/feedback_service.dart`,
  `lib/screens/profile_screen.dart`, `lib/screens/feedback_screen.dart`,
  `lib/screens/nostr_profile_screen.dart`,
  `lib/widgets/profile_switcher.dart`, `lib/widgets/shared_list.dart`,
  `lib/widgets/inbox_header.dart`.
- `lib/services/plugin_service.dart`: keep Twitter on/off only; remove the
  Email plugin and its default-on behavior.
- `lib/services/outbox_service.dart`: tweets only. Remove the Nostr and
  email enqueue/flush paths and the `ProfileService`/`NostrService` imports.
- `lib/services/sync_service.dart`: remove all inbox/email fetching,
  requests and ingestion (`EmailRequest`, `_fetchInboxEmails`,
  `acceptEmailRequest`, `deleteEmailRequest`, `_ackInbox`, `_ingestEmail`,
  `emailNote`). Keep the rest of sync.
- `lib/services/nostr_service.dart`: remove the event-publishing path that
  only served profiles/feedback. Keep relay queries, profiles, following,
  notes, highlights, NIP-05 resolution and relay settings.
- `lib/models.dart`: remove `SourceType.email`, `Contact`, `Share`, and
  `Highlight.shared`. Keep `OutboxItem` (tweets).
- `lib/db/app_database.dart`: remove share/contact/email/inbox methods,
  `SourceType.email` references, `importProfileData`/`getSourcesOf`, the
  feedback `nostr_events` cache, and the `shares`/`contacts` creation
  constants from `onCreate`.
- Keep `AppDatabase.activeProfile` and the `profile_id` columns internally.
  The value stays `'default'` and becomes invisible plumbing; removing the
  columns would force a destructive table rebuild for no user benefit.
- `NoteDrafts` keeps its `activeProfile` key segment (`'default'`).

### 3. Database migration (version 18)

This is a deliberately breaking release; no data-preservation gymnastics.
`onUpgrade` adds a frozen `oldVersion < 18` step that:

1. Deletes articles under sources with `type = 'email'`, then deletes those
   sources. (Their emailed content is gone; that is accepted.)
2. Drops the `shares`, `contacts`, `nostr_events` and `nostr_profiles`
   tables.
3. Deletes outbox rows whose `kind` is not `'tweet'` (queued Nostr/email
   sends can no longer be delivered).
4. Leaves `sources.profile_id` and `highlights.shared` in place (unused,
   harmless; a SQLite column rebuild is not worth the risk). Data under a
   non-`default` profile becomes invisible because the app always uses
   `'default'`; that is accepted.

Old upgrade steps that create `contacts`, `shares`, `nostr_events` and
`nostr_profiles` get frozen inline SQL, because `AGENTS.md` forbids old
steps referencing live constants. Fresh installs never create those tables
or caches.

A small idempotent preference cleanup (called from `main()` before
`runApp`) removes keys matching `profile_*`, `active_profile_id`,
`previous_profile_id`, `feedback_*`, `plugin_email_on` and
`share_last_profile`, so the removed profile's Nostr secret does not linger
in preferences or device backups. `main()` always uses the default
`AppDatabase.activeProfile`.

Published Nostr kind-0 metadata is not rewritten on upgrade: it may still
name a dead @einkreader.app address on third-party relays, exactly like any
other note already published there. The app no longer has the key or the
signing path to correct it, and a network write during launch would make
upgrades fail offline. Unpublishing is out of scope.

### 4. Web, infra and tooling

- Delete `site/` and `infra/` entirely.
- Delete `tool/release_notes.py`, `tool/nostr_release_note.py` and
  `tool/make_demo_video.sh` (all served the site).
- Delete `test/screenshots/demo_video_test.dart`.
- Keep `tool/play/play.mjs` and `tool/store_assets.py`. Retarget
  `store_assets.py` to brand sources moved from `site/public/brand/` to
  `store/brand/` (`icon-square-512.png`, `play-feature-graphic.png`);
  remove the `build-brand.mjs` regeneration line.
- Add `PRIVACY.md` at the repo root, adapted from the site policy: local
  storage, no accounts, no analytics, network calls only to the feeds,
  X and Nostr relays the user configures, plus user-initiated X/email
  sharing.
- Point the fork at itself: `UpdateService.repo`, the README download
  link, `docs/android-release.md` commands and the HTTP User-Agent URLs
  change from `xdamman/einkreader` to `kiinami/einkreader`. Otherwise the
  standalone sideload build would offer upstream releases that reinstate
  the proprietary features.
- Update `store/listing.md` and `store/README.md`: remove the public
  profile, Shared tab, @einkreader.app inbox, feedback, and account
  deletion; point the Play privacy-policy URL at the fork's `PRIVACY.md`
  (GitHub URL), remove the delete-account URL, and drop the upstream
  personal contact details in favour of a clear placeholder for the
  fork owner to fill in the Play Console.
- Update `README.md` and `AGENTS.md`: drop `site/`/`infra/`, the changelog
  requirement, site tests and site links; describe the release flow as a
  pubspec bump plus a tag, with GitHub-generated release notes.

### 5. Release workflow

`.github/workflows/release.yml`: remove the changelog-entry check and the
`tool/release_notes.py` step. Publish the release with
`generate_release_notes: true` instead of `body_path`. Keep the APK/AAB
builds, signing checks, permission checks and artifact upload unchanged.

### 6. Tests and goldens

- Delete tests that only cover removed features:
  `test/feedback_test.dart`, `test/inbox_ui_test.dart`,
  `test/email_inbox_test.dart`, `test/profile_test.dart`,
  `test/profile_storage_test.dart`, `test/multi_profile_test.dart`,
  `test/pipeline_share_test.dart`,
  `test/screenshots/feedback_shot_test.dart`,
  `test/screenshots/profile_shot_test.dart`.
- Update tests that touch removed surfaces: `migration_test.dart` (add the
  v17→v18 assertions: email articles and their highlights are deleted,
  shares/contacts/feedback caches go, only tweets remain in the outbox, and
  the other profile's data is untouched), `share_menu_test.dart` (no Send
  feedback), `more_from_feed_test.dart` and its shot test (no feedback
  line), `note_draft_test.dart` and `note_draft_shot_test.dart` (no profile
  channel), `relay_settings_test.dart` (no Nostr outbox test),
  `reading_settings_test.dart` (no contact-email assertion), and
  `test/screenshots/screenshot_test.dart` (Shared/Inbox absence is covered
  by the home widget tests and goldens, not this shot test).
- Delete obsolete golden PNGs for profile and feedback; regenerate the
  changed home/settings/article goldens.

## Verification

- `flutter pub get` (drops `bip340`; locks updated).
- `flutter analyze`.
- `flutter test`.
- `flutter test test/screenshots/screenshot_test.dart --update-goldens
  --dart-define=screenshots=true` (where the font/SDK environment allows).
- `rg -n "einkreader\\.app|ProfileService|FeedbackService|SourceType\\.email|ensureEmailSource|SharedList|ProfileScreen|FeedbackScreen" lib test`
  returns nothing outside historical migration/test comments.
- `rg` confirms `site/` and `infra/` are gone and no tracked file points at
  them.

## Calls made here (builder may adjust)

- Remove the now-unreachable Nostr profile viewer and its cache/avatars;
  Nostr reading and following remain.
- Accept the breaking upgrade: delete email/inbox data and old profile
  slots rather than re-homing or merging them.
- Point self-update, download links and release docs at this fork.
- Do not attempt a network kind-0 cleanup on upgrade; already-published
  relay metadata is outside the app's control.
- Keep internal `profile_id` database scoping with `'default'` rather than
  rebuilding core tables.
- About shows the app description and version only, no external links.
- Play privacy URL becomes the fork's GitHub `PRIVACY.md` URL.

## Left to the builder

- Exact wording and layout of the slimmed About section and updated store
  copy.
- Whether the preference cleanup lives in `main()` or a small service, as
  long as it runs once per launch and is idempotent.
- Test-by-test edits where a removed surface only needs an assertion
  dropped rather than a new one added.
