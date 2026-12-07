# OPML subscription import/export — design

**Date:** 2026-12-07
**Status:** approved

## Intent

Let the reader move its RSS subscriptions between einkreader and other feed
readers (FreshRSS, Miniflux, Feedly, NetNewsWire…) with OPML, without a full
library backup. The entry point is a new section on the existing Backup
settings screen, next to "Back up now" / "Restore from backup".

OPML describes feeds and folders only. X/Twitter, Nostr and Saved Links
sources cannot be represented, so they are neither exported nor changed by an
import.

## Goals

- **Export** every RSS source as OPML 2.0, with folders as nested outlines,
  and share the file through the system share sheet (same delivery as a
  backup).
- **Import** an `.opml` (or `.xml`) file: recreate folders, add each RSS feed,
  skip feeds already subscribed, and report how many were added/skipped.
- Import is additive and non-destructive: it never edits or removes existing
  sources, folders or articles.
- After a successful import, fetch the newly added feeds in the background,
  like the single "add RSS feed" flow does.
- Clear, friendly messages for an empty export, an unreadable/foreign file,
  and an import that contains no feeds.

Non-goals: OPML for X/Nostr sources; merging/overwriting an existing
subscription list; scheduling OPML imports; a general XML import.

Anti-goal: importing the same file twice should not duplicate feeds or
folders, and exporting/importing must not touch anything the user did not ask
to change.

## Constraints

- Flutter 3.44.2 / CI in `.github/workflows/release.yml`; `flutter analyze`
  and `flutter test` must pass.
- No database schema change: `sources` already has `type`, `title`, `url`,
  `folder_id`; folders are single-level and already have insert/get methods.
- The `xml` package is already a dependency (feed parser), `file_picker` and
  `share_plus` are already used by the Backup section.
- E-ink UI rules: plain text buttons, no animations/shadows; reuse the
  existing `OutlinedButton.icon` style and toasts.
- Existing source sorting is alphabetical in the UI, so imported order does
  not need to be preserved visually.

## Approaches

1. **Trust the file on import** *(chosen)*. Insert feeds immediately with the
   OPML `title`/`text`, then sync them in the background. Fast, works
   offline, and a 200-feed export imports in one pass. A dead URL shows up as
   that source's refresh error afterwards, which the sources screen already
   displays.
2. **Verify every feed first** (fetch each `xmlUrl`, use the live title,
   import only reachable feeds). More accurate titles, but slow for large
   lists, fails offline, and silently drops feeds that are temporarily down.
   Rejected.
3. **Export by saving with the file picker** instead of sharing. Works
   offline and avoids the share sheet, but differs from how backups leave the
   app and adds a second storage flow. Rejected in favour of the share sheet.

## Design

### New service: `lib/services/opml_service.dart`

No state, no singletons needed; pure helpers plus database work, so it is
easy to unit test.

**Export**

- `String buildOpml(List<Source> sources, List<Folder> folders)` returns
  OPML 2.0 built with `XmlBuilder` (which escapes titles/URLs):
  - `<head><title>einkreader subscriptions</title></head>`
  - `<body>` contains, in order:
    - each folder that has at least one RSS source, as
      `<outline text="…" title="…">` containing that folder's feeds;
    - RSS sources without a folder, directly under `<body>`.
  - Feed outline:
    `<outline type="rss" text="…" title="…" xmlUrl="…"/>`.
  - Only `SourceType.rss` is exported; folders left without an RSS source
    are omitted.
- `Future<File> writeExport(...)` (or the settings screen writes the
  returned string) creates `einkreader-subscriptions.opml` in the temporary
  directory as UTF-8, and the settings screen shares it with
  `Share.shareXFiles`, subject "einkreader subscriptions".
- Empty RSS list: do not create or share a file; toast "No RSS feeds to
  export."

**Import**

- `Future<OpmlImport> import(String xmlString, AppDatabase db)`:
  - Parse with `XmlDocument.parse`; find the first `<body>`; on a parse error
    or missing body throw `FormatException('Not an OPML file')`.
  - Walk top-level outlines recursively:
    - an outline with an `xmlUrl` attribute is a feed;
    - an outline without `xmlUrl` is a folder when it has child outlines.
  - Attribute lookup is case-insensitive for `text`, `title`, `xmlUrl`,
    `category` (real exports vary).
  - Feed title: `title`, else `text`, else the URL's host; if all are empty
    use the URL so the first sync can replace it (existing sync behavior).
  - Folder name: the nearest enclosing folder outline's `title`/`text`. The
    app is single-level, so deeper nesting is flattened to that nearest
    folder. If a feed has no enclosing folder but has a `category` attribute
    (e.g. `/Tech,/News`), use the last path segment of its first entry.
  - Reuse an existing folder whose title matches case-insensitively; create
    the rest with `db.insertFolder`. Folder names are trimmed; blank names
    are ignored (feeds go to the top level).
  - Skip a feed when its `xmlUrl` (trimmed) already exists as an RSS source
    or was already seen earlier in this file. Count both as "skipped".
  - Insert with `db.insertSource(Source(type: SourceType.rss, title, url,
    folderId, createdAt: now + index))`.
  - Return the inserted `Source`s plus added/skipped counts
    (`OpmlImport` value object) so the caller can sync and toast.

### Settings UI

In `settings_screen.dart`, `_backupSection()` gains, after the restore
button and its progress block:

- a `Divider`, then a bold heading **"Subscriptions (OPML)"**;
- description: "Move your RSS feeds to and from other reader apps. Folders
  are kept; X and Nostr sources aren't included.";
- `OutlinedButton.icon` **"Export subscriptions"** (`Icons.upload_file` or
  similar) sharing the generated file;
- `OutlinedButton.icon` **"Import subscriptions"** (`Icons.file_open`),
  opening `FilePicker.platform.pickFiles(type: FileType.custom,
  allowedExtensions: ['opml', 'xml'])`, reading the file as UTF-8 (strip a
  leading BOM), importing, then:
  - toast `Added N feed(s), skipped M already subscribed.` (wording covers
    folders implicitly);
  - toast `No RSS feeds found in that file.` when N == 0 and M == 0;
  - `unawaited(SyncService.instance.syncSources(imported))` (that method is
    already a no-op while a sync runs);
  - errors go through `friendlyError(e, doing: 'importing subscriptions')`,
    with the not-an-OPML `FormatException` reading clearly.
- A local `_opmlBusy` flag disables both buttons and relabels them
  "Exporting…"/"Importing…" while running, independent of
  `_backupBusy` (OPML is small and quick).

### Tests

- New `test/opml_test.dart`, using the existing ffi database setup
  (`AppDatabase.debugReset`, `debugDatabasePath`):
  - export contains only RSS feeds, nests folder members, keeps top-level
    feeds at body level, omits folders with no RSS sources, and escapes
    `&`/`<` in titles and URLs;
  - import of a nested OPML recreates folders, assigns feeds, reuses an
    existing folder with the same name, and falls back through title → text →
    host → URL;
  - import skips an already-subscribed URL and duplicates within the file,
    and reports added/skipped counts;
  - category-attribute feeds land in the named folder;
  - non-OPML input throws `FormatException`;
  - an import with no feeds returns zero counts and creates nothing.
- A widget test in `test/reading_settings_test.dart` (or a small new file)
  opens `SettingsScreen(section: SettingsSection.backup)`, asserts the
  "Subscriptions (OPML)" heading and both buttons are present. File picking
  and sharing stay out of widget tests.
- No goldens change unless the Backup screenshot is captured; regenerate and
  commit PNGs only if it is.

## Left to the builder

- Exact icon choices and heading spacing within the existing Backup section.
- Whether to include `<dateCreated>` in the OPML head (optional; harmless).
- Exact toast wording, within the meaning above.
- Whether `OpmlImport` carries the inserted list separately from counts.
- Treating `http://` vs `https://` or trailing-slash URL variants as the same
  feed; not required — exact URL matching is the specified behavior.
