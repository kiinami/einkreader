# The river — design

**Date:** 2026-12-07
**Status:** approved

## Intent

The feed is an inbox. It lists every article ever fetched, newest first, with
unread counts on the chips, bold "new" titles and a "Mark all as seen" bar.
Opening it is a reminder of everything you have not read.

This design turns the Feed tab into a river. New articles arrive at the top,
you read what catches your eye, and what you do not touch is **deleted** when
its source's lifespan runs out. Nothing is owed. There are no counts, no
bold-new, no catch-up bar. A waterline marks what arrived since your last
visit, and an ambient-closure message appears once you have seen it.

"Deleted" is literal: the row, the stored Markdown, the cached images and the
archive mirror file go, and the same item is never fetched again. Read,
saved, favorited, highlighted and half-read articles are kept. Everything
else is let go, and the upgrade to this version starts from a clean library
(see [Upgrade](#9-upgrade-a-clean-slate)).

Folders already are Currents and stay as they are. Voices, colour themes and
motion are out of scope: this is an e-ink screen.

## Goals

- The **Feed tab** shows only live river content: unread, unsaved,
  unfavorited, unhighlighted articles inside their source's lifespan.
- **Discard** everything else that is unread and untouched when its lifespan
  ends — database row, text, images, archive mirror — and never resurrect it.
- A **waterline** dividing "arrived since your last visit" from everything
  below, fixed for the session, resetting after 30+ minutes away.
- **Ambient closure** once every new article has been on screen, with no
  number involved.
- **Per-source lifespan**: 3h, 8h, 18h, 3d, 7d or forever.
- Quiet the inbox signals: no unread counts, no bold-new, no "Mark all as
  seen" bar.

## Non-goals

- Voices, followed writers, author pages.
- Themes, greyscale fading, haptics, spring animation, keyboard palette.
- Sync services other than the existing local sources.
- Retention of *read* articles: they stay forever in the Read tab. (A future
  "read retention" feature can address that separately.)
- Restoring the feed's scroll position between launches.
- Multi-level folders: folders stay single-level.
- Changing To Read, Read, Highlights or Search, except for removing unread
  counts and bold-new where they appear, and for the Read tab's ★ Favorites
  chip including unread favorites (section 2).

## Anti-goals

- A discarded article resurfacing from the next sync of the same source.
- Discarding a read, saved, favorited, highlighted, partially read article, or
  the article currently open in the reader.
- Any unread number, badge or count anywhere in the app.
- Deleting a source leaving its tombstones behind.
- The purge failing a sync, or breaking the app offline.
- An "Older" or "Archived" pile that recreates the backlog. The river is the
  only view of unread content; what it lets go is gone.

## Constraints

- E-ink theme (`lib/theme.dart`): pure black/white, 1px rules, no shadows,
  animations, splashes or colour accents. The waterline is a rule and small
  caps, not a blue tint.
- Flutter 3.44.2; `flutter analyze` and `flutter test` are gates.
- SQLite schema is versioned in `lib/db/app_database.dart`. This change bumps
  it to 19. Upgrades are a breaking reset: `_onUpgrade` drops every table and
  recreates the schema. No data is preserved. This is explicitly accepted —
  the library is single-user and losing it on update is fine — so there is no
  `_addColumnIfMissing` step and no data-preserving migration test.
- Offline-first: the purge runs against the local database and filesystem; it
  must work with no network.
- Backups zip the SQLite database plus the archive. A discarded article is
  absent from later backups; only a backup taken before the discard can bring
  it back.
- `AppDatabase.activeProfile` scoping (`_profileSources`) is kept on every new
  query.

## Approaches

1. **Nuclear river** *(chosen)*. The feed lists only live items and the rest
   are purged at the end of their lifespan. It is the only version that
   actually stops being an inbox: nothing accumulates, so there is nothing to
   clear, and "caught up" is true by construction. Cost: irreversible
   deletion, a tombstone table, archive and image cleanup, and an upgrade
   that starts from a clean library.
2. **Calm river without purge**. Same feed filtering, waterline and closure,
   but items are only hidden and stay searchable forever. Cheaper and
   reversible, but the archive still grows without bound and the hidden
   backlog is an inbox you cannot see — the philosophy is only skin deep.
   Rejected.
3. **A separate River tab**, leaving the Feed tab untouched. Safest to try and
   easy to A/B, but the app then has two answers to "what do I read today",
   and the calm one competes with the inbox one. Rejected.

## Design

### 1. Lifespan on sources

**Model** (`lib/models.dart`): `Source` gains `lifespanSecs` (`int`, `0` =
keep forever), included in `copyWith`, `toMap` and `fromMap`.

Presets, as constants with labels:

| Label | Seconds |
|---|---|
| 3 hours | 10 800 |
| 8 hours | 28 800 |
| 18 hours | 64 800 |
| 3 days (default) | 259 200 |
| 7 days | 604 800 |
| Keep forever | 0 |

`SourceType.savedLinks` is created and migrated with `0`: saving a link is a
deliberate act, not something the river may take back. Every other source
type (RSS, X bookmarks/likes, Nostr notes/long reads/bookmarks/likes) gets
the 3-day default. X bookmarks and likes are a *source of content*, not this
app's "save"; they age like anything else unless the reader sets otherwise.

**Database**: `sources.lifespan_secs INTEGER NOT NULL DEFAULT 259200`.
`insertSource`/`updateSourceLifespan` write it.

**UI** (`lib/screens/sources_screen.dart`): the source row's ⋮ menu gains a
"Lifespan" section listing the six presets with the current one checked
(plain text items, as the menu already uses). The source's stats line gains
"keeps 3d" / "kept forever" so the setting is visible without opening the
menu. The source chip's long-press menu in the Feed may offer the same; not
required.

The Sources screen stops showing unread counts (its stats line currently ends
with "· N unread"): the row shows downloaded/read/size/highlights only.

### 2. What the Feed shows

The river is the purge set, plus anything currently being read:

```sql
read = 0
AND (
  scroll_position > 0                      -- being read: always in the river
  OR (
    read_later = 0
    AND favorite = 0
    AND NOT EXISTS (SELECT 1 FROM highlights h WHERE h.article_id = a.id)
    AND (s.lifespan_secs = 0 OR listedAt >= now - s.lifespan_secs * 1000)
  )
)
```

(`listedAt` is the existing `MIN(COALESCE(published_at, created_at),
created_at)`.) A half-read article stays in the river and under Resume reading
even when it is saved, starred, highlighted or older than its lifespan, until
it is finished — which also preserves today's behaviour for a half-read saved
link. It is never discarded while `scroll_position > 0`.

The consequence, which is intentional: reading, saving, favoriting or
highlighting an article **takes it out of the river**. It is not lost — it
moves to Read, To Read, Favorites or Highlights, or is found by search. This
is what keeps the river bounded even for articles that never age out. It also
means a row disappears after you swipe it read, once the list reloads; the
reader's "back" lands on a list that has already let it go.

**Favorites need a home.** Because a starred unread article leaves the river
and the Read tab's ★ chip currently filters `read == 1 && favorite == 1`, that
★ chip now lists **all** favorites, read or not (ordered by read time when
read, by `listedAt` when not). This is the one Read-tab behaviour change the
design makes; without it, starring an unread article would leave it reachable
only by typing a search for its text.

The home screen currently loads every article once (`_load`) and derives the
per-tab lists, counts and facets in Dart. The river list is derived there too,
from `_sources`' lifespans; no second query is needed. The purge keeps the
database from growing without bound, so this stays affordable.

The per-source screen (`SourcesScreen` → `ArticleListScreen`, also reached
from the reader's "See all from this feed" link) is unchanged: it is the
source's archive of everything still in the database — read articles and the
live river — with its All/Unread toggle. Because the purge has already
deleted the rest, it cannot be used to bypass the river; after a sync its
Unread list is the river.

Sort order, day grouping and the Resume reading section are unchanged. There
is no "older" expansion: search, Read, To Read and Highlights are the only
places older items live.

### 3. Discarding

**When.** `SyncService.discardExpiredArticles()` runs:

- at the end of every `syncAll()` (whether or not individual sources failed),
  after the refreshes and content downloads, and
- once on app start after the first load, so the river ages without a network.

It is guarded by an in-flight flag and is idempotent. It runs in chunks and
never throws into the sync: a failure is logged and the next run retries.

**Predicate.** For each source with `lifespan_secs > 0`, discard articles
older than that source's lifespan that are unread and untouched:

- unread (`read = 0` and no `read_at`),
- not in progress (`scroll_position = 0`),
- not saved (`read_later = 0`), not favorited (`favorite = 0`),
- not highlighted (no row in `highlights`),
- not the article currently open in the reader
  (`SyncService.openArticleId`).

`seen_at` is not an exemption: seeing is not reading. An article merely
scrolled past is let go like any other unread one.

**Per article**, in a transaction per chunk:

1. Insert a tombstone: `discarded_articles(source_id, guid, discarded_at)`.
2. Delete the `articles` row. The existing FTS delete trigger removes its
   search row.
3. Delete its archive mirror file and any cached images that no remaining
   article references (see below).

**Archive and images.** The archive holds one `.md` per article under
`YYYY/<source-slug>/`, plus images in `YYYY/<source-slug>/images/` shared by
that source's articles. A new `ArchiveStore.deleteArticleMirror(source,
article)` computes the filename (date + slug) and deletes the file **only if**
its YAML frontmatter `url`/`title` matches the article; filenames can collide
when two same-day articles share a title, and the mirror must never take the
other article's file.

Images are content-addressed per source directory. Collect
`ArchiveStore.localImages(content)` for the discarded articles, then delete a
rel only if no remaining article's `content_markdown` still references it
(escape `LIKE` wildcards in the rel, or compare with `instr()`), so images
shared with a kept article stay. The daily `releaseUnusedImages` pass is
unchanged and still handles unread image demotion for kept articles.

**Tombstones.** New table:

```sql
CREATE TABLE discarded_articles (
  source_id INTEGER NOT NULL,
  guid TEXT NOT NULL,
  discarded_at INTEGER NOT NULL,
  PRIMARY KEY (source_id, guid)
)
```

`articleExists()` returns true for a tombstoned `(sourceId, guid)`, and
`insertArticleIfNew()` refuses it, so a feed that keeps serving an old item
(the X bookmark list in particular) cannot resurrect it. Tombstone checks are
by source + GUID only; the existing cross-source canonical-URL dedupe is not
tombstoned, so the same story arriving from a different source is a genuine
new arrival. `deleteSource()` also deletes the source's tombstones. They are
tiny (a few dozen bytes each) and are kept indefinitely; they are the record
that the river let something go.

**No notice.** Discarding is silent: no toast, no count, no undo. The
lifespan is visible on the source, and that is the whole feedback loop.

**Ordering.** Discard first, then `releaseUnusedImages`, so discarded
articles' images are not worked on after their rows are gone.

### 4. Waterline

A new `lib/services/river_session.dart` owns session state in
`SharedPreferences` (like `ReadingSettings`), with pure functions for tests:

- `river_session_started_at` — when this session began.
- `river_session_anchor_at` — the end of the previous visit. The waterline
  sits at the first river article whose `listedAt` is **after** this anchor.
- `river_last_pause_at` — when the app was last backgrounded.

Newness is measured by `listedAt` (publication time, clamped to arrival),
matching the feed's sort order. A report published before your visit but
fetched after it sorts below the line and is not marked NEW; this is accepted
so the "new" block stays contiguous in a list sorted by `listedAt`.

Rules:

- On launch or resume, if `now - last_pause_at >= 30 minutes` (or there is no
  state yet), a new session starts: anchor = `last_pause_at`, session start =
  now. Within 30 minutes the current session continues and the anchor does not
  move.
- The anchor is also written when the app pauses (`didChangeAppLifecycleState`
  paused/hidden), together with the existing "record shown" pass.
- Within a session the line never moves, including when a manual sync inserts
  new items; those land above it.
- First ever run: no anchor, so no line.

**Rendering** (`lib/widgets/article_feed.dart`): the feed receives the anchor
(ms) and, for the current filter, splits the list at the boundary. Between the
last newer article and the first older one it renders a thin double rule with
a small right-aligned "NEW" (no sentence, no colour). If every article in the
current filter is newer, the line goes below the last one. If none is newer,
there is no line. Filtered views (folder, source, X author) use the same
global anchor.

The waterline is a position, not a count: it does not move as you scroll and
it creates no obligation.

### 5. Ambient closure

New articles are the river items above the waterline for the current filter.
`HomeScreen` keeps a session-local set of article ids passed to `onShown` (the
feed already reports every rendered row; it is the same hook that records
"seen", but this set is not persisted).

- When the set of new articles in the current filter is non-empty and every
  one of them has been shown this session, the waterline is replaced by a
  centred closure rule: a thin rule, a small-caps line, a thin rule.
- When the filter has no new articles at all, the closure line appears at the
  very top of the feed, before the articles. If the river is empty (nothing
  new and nothing within lifespan), the closure line is the whole screen.
- Phrases are time-aware, chosen deterministically per visit: morning
  "A quiet morning.", afternoon "The current is still.", evening "A peaceful
  evening." Outside those, "Nothing demands your attention." One line only;
  no icon, no animation, no haptic.
- Leaving without reaching it is fine: the next visit simply starts a new
  session.

The existing empty-sources call to action ("Add source"/"Suggested") is
unchanged and takes priority when there are no sources at all.

### 6. Removing the inbox signals

- **Chip counts**: `_SourceFilterBar` loses the per-source, per-folder and
  per-author numbers, the aggregate "All" number and the bold styling around
  them. Chips still select sources, folders and authors, show sync spinners,
  and keep the error dot.
- **Chip presence**: source and folder chips are now structural — a configured
  source (or a folder with at least one source) keeps its chip whether or not
  the river currently has anything for it, because a chip is a current, not a
  count. Author chips stay derived from what the river currently holds. A
  selected chip whose river empties stays selected and shows the closure
  screen; the selection only falls back to All when the source or folder is
  actually removed. This replaces today's "appears once it has articles"
  rule.
- **Bold new**: `ArticleFeed`, search results (`search_screen.dart`) and the
  reader's "More from this feed" list all render titles at normal weight;
  `isNew` is no longer shown anywhere. The row's read marker and swipe
  actions are unchanged.
- **"Mark all as seen"**: the `_MarkSeenBar` and its undo are removed. The
  `seen_at` field and `markArticlesSeen` stay as quiet data (read implies
  seen; opening an article marks it seen), with no UI depending on them.
- **Reader**: "See all N unread ›" (`article_screen.dart`) becomes
  "See all from this feed ›", with no number. That was the last caller of
  `unreadCountsBySource`, which is deleted.
- **Sources screen**: the folder row loses its "· N unread" suffix and the
  screen stops loading unread counts at all.
- The Read tab's per-source numbers count *read* articles and are navigation,
  not obligation; they stay.

### 7. Files touched

- `lib/models.dart` — lifespan field, presets, defaults.
- `lib/db/app_database.dart` — schema v19, upgrade wipe, tombstone table and
  checks, source lifespan writes, tombstone cleanup on source delete.
- `lib/services/sync_service.dart` — `discardExpiredArticles`, hook into
  `syncAll`, `articleExists`/`insertArticleIfNew` tombstones (the DB methods
  themselves), open-article guard.
- `lib/services/archive_store.dart` — mirror deletion with frontmatter check,
  helper for reference-free images.
- `lib/services/river_session.dart` — new session/anchor service.
- `lib/screens/home_screen.dart` — river list derivation, waterline anchor,
  closure tracking, counts/bar removal, discard on launch.
- `lib/widgets/article_feed.dart` — waterline and closure rendering, bold
  removal.
- `lib/screens/sources_screen.dart` — lifespan menu, stats line, folder/source
  unread removal.
- `lib/screens/article_screen.dart` — "See all from this feed" without a
  count.
- `lib/screens/search_screen.dart` — no bold-new in results.
- `lib/screens/article_list_screen.dart` — unchanged (source archive; see
  section 2).

### 8. Tests

New `test/river_retention_test.dart`:

- read / saved / favorite / highlighted / half-read / open articles are not
  discarded; `seen` is not an exemption;
- per-source lifespan is honoured (3h vs 7d vs forever), and `savedLinks`
  defaults to forever;
- a discarded article's row and FTS row are gone, its mirror `.md` and
  unshared images are gone, and images shared with a kept article survive;
- a mirror file whose frontmatter belongs to a different article is not
  deleted when the colliding title is discarded;
- a tombstone blocks `articleExists` and `insertArticleIfNew` for the same
  `(source, guid)`, but not the same canonical URL from a different source;
- `deleteSource` removes its tombstones;
- the purge is a no-op offline and never throws.

New `test/river_session_test.dart` (pure functions with a fixed clock):

- a new session after 30+ minutes away uses the previous pause as the anchor;
- a resume within 30 minutes keeps the anchor;
- no anchor on the first run;
- the anchor does not move mid-session;
- an article published before the anchor but fetched after it is not NEW
  (`listedAt` semantics).

New/updated `test/river_feed_test.dart` (widget):

- no unread counts, no bold-new, no "Mark all as seen" bar;
- no unread number in the reader's "See all from this feed" link, the folder
  rows, or search results, and no bold-new in search;
- the waterline appears between newer and older articles, below the last when
  all are newer, and not at all when none are;
- closure appears only after all new articles have been shown, at the top
  when there is nothing new, and as the whole screen when the river is empty;
- filtered views use the same anchor;
- a half-read article past its lifespan stays in the Feed and in Resume
  reading;
- the Read tab's ★ Favorites lists a starred unread article;
- a configured source keeps its chip when its river is empty and stays
  selected, showing the closure screen.

`test/migration_test.dart`: opening a pre-river (v17/v18) database wipes it —
sources, articles and highlights are empty — and leaves the v19 schema
(`sources.lifespan_secs`, `discarded_articles`) in place.

`test/mark_seen_test.dart` and the home facet tests lose their count/bold
assertions or are replaced by the river feed test. Golden screenshots:
regenerate and commit after the feed and sources screens change.

### 9. Upgrade: a clean slate

Database version 19. This is a deliberate breaking change: there is no
migration.

- `_onCreate` grows the new shape (`sources.lifespan_secs`, the
  `discarded_articles` table).
- `_onUpgrade` drops every table, trigger and FTS index, then runs
  `_onCreate`. The whole library — sources, articles, highlights, outbox,
  folders, tombstones — is gone on the first launch after the update.
- The lifespan column therefore starts at its 3-day default for every source
  the reader adds again; `savedLinks` is created as "Keep forever" the first
  time it is needed.

Consequences, accepted in advance:

- Re-add sources after upgrading. An old backup restored into this build is
  also wiped on open, so it is not a way around the reset; backups taken from
  this version onward behave normally.
- There is no confirmation dialog and no undo. The first launch eats the
  library.

## Risks

- **Irreversible by design.** Silent deletion is the feature; the only safety
  nets are the exemptions and a backup. The lifespan is shown on each source
  so it is never invisible.
- **The update itself wipes the library.** Sources must be re-added, and
  pre-upgrade backups are not recoverable through this build (they are wiped
  on open too). Explicitly accepted for this single-user library.
- **A source that re-serves old GUIDs** (X bookmarks, a feed with a long
  window) cannot resurrect items because of the tombstones. Tombstones are
  kept forever; the cost is negligible.
- **Read articles grow forever** in the Read tab. Out of scope here, but it is
  the next place where a retention rule may be wanted.
- **The first purge is a large batch** for a years-old library. It runs in
  chunks; the Sources stats shrink visibly and the app must stay responsive.

## Left to the builder

- Chunk size, transaction boundaries and `LIKE` escaping in the discard and
  image-reference checks.
- Exact waterline styling (rule weight, label placement) and the closure
  phrase pool/selection rule.
- Lifespan menu: flat items in the existing ⋮ menu vs. a submenu/dialog.
- Whether the same lifespan control appears in the feed's chip menu.
- Exact wording of the "kept forever"/"keeps 3d" stats-line suffix.
- Test file organisation and whether the widget tests reuse `home_facets`
  helpers.
