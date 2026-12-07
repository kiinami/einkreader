# OPML Subscription Import/Export Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add OPML export and import for RSS subscriptions to the Backup settings screen.

**Architecture:** A new `OpmlService` builds and parses OPML 2.0 with the existing `xml` package and works through `AppDatabase`. The Backup section of `settings_screen.dart` gains two buttons that write a temp `.opml` file / pick one back, using the same share-sheet and file-picker patterns as backups.

**Tech Stack:** Flutter/Dart, `xml`, `file_picker`, `share_plus`, `path_provider`, sqflite (ffi in tests).

**Spec:** `docs/superpowers/specs/2026-12-07-opml-import-export-design.md`

## Global Constraints

- Flutter 3.44.2; `flutter analyze` and `flutter test` must pass.
- No database schema change.
- OPML covers `SourceType.rss` only; X/Twitter, Nostr and Saved Links sources are never exported and never changed by import.
- Import is additive: never edits or removes existing sources, folders or articles.
- Import trusts the file: no network verification; feeds are inserted immediately and synced afterwards.
- Exact URL matching for duplicates (trimmed); no http/https or trailing-slash normalization.
- E-ink UI rules from `lib/theme.dart`: plain black/white, 1px borders, no animations/shadows/ripples.
- Follow existing code style; no new dependencies.

## Review Focus

- Titles and feed URLs containing `&`, `<` or quotes: export must produce valid escaped XML and import must decode them back unchanged. (Task 1 export test, Task 2 round-trip test.)
- Duplicate feed URLs, whether already subscribed or repeated inside one file: no duplicate sources and the skipped count is right. (Task 2.)
- Feed outlines with missing/blank `text` and `title`: still import with the URL host, never an empty title. (Task 2.)
- Deeply nested or blank-named folder outlines: no crash, no empty folders, feeds still land in a single folder level. (Task 2.)
- A picked non-OPML/HTML file, or one with a UTF-8 BOM: clean `FormatException` with no partial DB writes; BOM is tolerated. (Task 2.)

---

### Task 1: OPML export

**Files:**
- Create: `lib/services/opml_service.dart`
- Create: `test/opml_test.dart`

**Interfaces:**
- Consumes: `AppDatabase.getSources()`, `AppDatabase.getFolders()`, `Source`, `Folder`, `SourceType.rss`.
- Produces:
  - `class OpmlService { OpmlService({AppDatabase? database}); static const fileName = 'einkreader-subscriptions.opml'; static String buildOpml(List<Source> sources, List<Folder> folders); Future<File?> createExport({Directory? outputDir}); }`
  - `createExport` returns `null` when there is no RSS source.

- [ ] **Step 1: Write the failing export tests**

Create `test/opml_test.dart` with the shared ffi setup plus these tests:

```dart
import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/models.dart';
import 'package:einkreader/services/opml_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    tmp = Directory.systemTemp.createTempSync('einkreader_opml');
    AppDatabase.instance.debugDatabasePath = p.join(tmp.path, 'test.db');
    await AppDatabase.instance.debugReset();
  });

  tearDown(() async {
    await AppDatabase.instance.debugReset();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('export nests folders, includes only RSS and escapes XML', () async {
    final db = AppDatabase.instance;
    final news = await db.insertFolder('News & Views');
    await db.insertSource(Source(
        type: SourceType.rss,
        title: 'A & B',
        url: 'https://a.example/feed?x=1&y=2',
        folderId: news.id,
        createdAt: 1));
    await db.insertSource(Source(
        type: SourceType.rss,
        title: 'Top <Feed>',
        url: 'https://top.example/feed',
        createdAt: 2));
    await db.insertSource(Source(
        type: SourceType.twitterBookmarks,
        title: 'Twitter person',
        url: 'someone',
        createdAt: 3));

    final file = await OpmlService().createExport(outputDir: tmp);
    expect(file, isNotNull);
    final xml = file!.readAsStringSync();

    expect(xml, contains('<opml version="2.0">'));
    expect(xml, contains('text="News &amp; Views"'));
    expect(xml, contains('xmlUrl="https://a.example/feed?x=1&amp;y=2"'));
    expect(xml, contains('text="Top &lt;Feed&gt;"'));
    expect(xml, contains('https://top.example/feed'));
    expect(xml, isNot(contains('someone')));
    expect(xml, isNot(contains('Twitter person')));
  });

  test('export returns null when there are no RSS feeds', () async {
    final db = AppDatabase.instance;
    await db.insertFolder('Empty');
    await db.insertSource(Source(
        type: SourceType.nostrNotes,
        title: 'Nostr',
        url: 'npub1x',
        createdAt: 1));

    final file = await OpmlService().createExport(outputDir: tmp);
    expect(file, isNull);
  });
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/opml_test.dart`
Expected: FAIL — `opml_service.dart` does not exist.

- [ ] **Step 3: Implement export in `lib/services/opml_service.dart`**

Use this exact public shape; imports are `dart:io`, `package:path/path.dart as p`, `package:path_provider/path_provider.dart`, `package:xml/xml.dart`, `../db/app_database.dart`, `../models.dart`.

Implement `buildOpml` as:

- Filter to `SourceType.rss`; sort feeds by `title.toLowerCase()`.
- Sort folders by `title.toLowerCase()`.
- Emit `<?xml version="1.0" encoding="UTF-8"?>` then
  `<opml version="2.0"><head><title>einkreader subscriptions</title></head><body>…</body></opml>`
  using `XmlBuilder`.
- For each folder that has at least one RSS member, emit
  `<outline text="…" title="…">` with its feeds nested inside.
- Then emit RSS feeds whose `folderId` is null or does not match any folder
  directly under `<body>`.
- Each feed is `<outline type="rss" text="…" title="…" xmlUrl="…"/>`.
  Attribute order matters only for readability.
- Let `XmlBuilder` escape values; never hand-concatenate XML.

Implement `createExport`:

```dart
Future<File?> createExport({Directory? outputDir}) async {
  final sources = await _db.getSources();
  final folders = await _db.getFolders();
  if (!sources.any((s) => s.type == SourceType.rss)) return null;
  final dir = outputDir ?? await getTemporaryDirectory();
  final file = File(p.join(dir.path, fileName));
  await file.writeAsString(buildOpml(sources, folders), flush: true);
  return file;
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/opml_test.dart`
Expected: PASS (2 tests).

- [ ] **Step 5: Analyze**

Run: `flutter analyze`
Expected: no issues.

- [ ] **Step 6: Commit**

```bash
git add lib/services/opml_service.dart test/opml_test.dart
git commit -m "OPML: export RSS subscriptions and folders"
```

---

### Task 2: OPML import

**Files:**
- Modify: `lib/services/opml_service.dart`
- Modify: `test/opml_test.dart`

**Interfaces:**
- Consumes: `AppDatabase.getSources()`, `AppDatabase.getFolders()`, `AppDatabase.insertFolder(String)`, `AppDatabase.insertSource(Source)`; Task 1's `OpmlService`.
- Produces:
  - `class OpmlImport { final List<Source> added; final int skipped; const OpmlImport({required this.added, required this.skipped}); }`
  - `Future<OpmlImport> OpmlService.importXml(String xmlString)`

- [ ] **Step 1: Write the failing import tests**

Append these tests to `test/opml_test.dart`:

```dart
test('import recreates nested folders and keeps top-level feeds', () async {
  const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<opml version="2.0"><head><title>x</title></head><body>
  <outline text="Tech">
    <outline text="Alpha" type="rss" xmlUrl="https://alpha.example/feed"/>
    <outline text="Beta" title="Beta Blog" type="rss"
             xmlUrl="https://beta.example/feed"/>
  </outline>
  <outline text="Top" type="rss" xmlUrl="https://top.example/feed"/>
</body></opml>''';

  final result = await OpmlService().importXml(xml);
  expect(result.added, hasLength(3));
  expect(result.skipped, 0);

  final sources = await AppDatabase.instance.getSources();
  final folders = await AppDatabase.instance.getFolders();
  final tech = folders.firstWhere((f) => f.title == 'Tech');
  final alpha = sources.firstWhere((s) => s.url == 'https://alpha.example/feed');
  final beta = sources.firstWhere((s) => s.url == 'https://beta.example/feed');
  final top = sources.firstWhere((s) => s.url == 'https://top.example/feed');

  expect(alpha.title, 'Alpha');
  expect(alpha.folderId, tech.id);
  expect(beta.title, 'Beta Blog');
  expect(beta.folderId, tech.id);
  expect(top.folderId, isNull);
});

test('import reuses an existing folder with the same name', () async {
  await AppDatabase.instance.insertFolder('Tech');
  const xml = '''<opml version="2.0"><body>
    <outline text="Tech">
      <outline text="A" xmlUrl="https://a.example/feed"/>
    </outline>
  </body></opml>''';

  await OpmlService().importXml(xml);
  expect((await AppDatabase.instance.getFolders()).where(
      (f) => f.title.toLowerCase() == 'tech'), hasLength(1));
});

test('import skips existing and repeated URLs and reports counts', () async {
  await AppDatabase.instance.insertSource(Source(
      type: SourceType.rss,
      title: 'Existing',
      url: 'https://old.example/feed',
      createdAt: 1));
  const xml = '''<opml version="2.0"><body>
    <outline text="Old" xmlUrl="https://old.example/feed"/>
    <outline text="New" xmlUrl="https://new.example/feed"/>
    <outline text="New again" xmlUrl="https://new.example/feed"/>
  </body></opml>''';

  final result = await OpmlService().importXml(xml);
  expect(result.added, hasLength(1));
  expect(result.skipped, 2);
  expect(await AppDatabase.instance.getSources(), hasLength(2));
});

test('import falls back title -> text -> host -> URL and decodes entities',
    () async {
  const xml = '''<opml version="2.0"><body>
    <outline title="A &amp; B" text="Text loses"
             xmlUrl="https://amp.example/feed?a=1&amp;b=2"/>
    <outline text="Text wins" xmlUrl="https://two.example/feed"/>
    <outline xmlUrl="https://three.example/feed"/>
    <outline xmlUrl="/not/a/url"/>
  </body></opml>''';

  final result = await OpmlService().importXml(xml);
  expect(result.added.map((s) => s.title), [
    'A & B',
    'Text wins',
    'three.example',
    '/not/a/url',
  ]);
  expect(result.added.first.url, 'https://amp.example/feed?a=1&b=2');
});

test('import uses the category attribute when there is no outline folder',
    () async {
  const xml = '''<opml version="2.0"><body>
    <outline text="Cat" category="/Tech/Web,/News"
             xmlUrl="https://cat.example/feed"/>
  </body></opml>''';

  await OpmlService().importXml(xml);
  final folder = (await AppDatabase.instance.getFolders()).single;
  expect(folder.title, 'Web');
});

test('import flattens deep folders and ignores empty folder names', () async {
  const xml = '''<opml version="2.0"><body>
    <outline text="Outer">
      <outline text="">
        <outline text="Inner">
          <outline text="Deep" xmlUrl="https://deep.example/feed"/>
        </outline>
      </outline>
    </outline>
  </body></opml>''';

  await OpmlService().importXml(xml);
  final folders = await AppDatabase.instance.getFolders();
  expect(folders.map((f) => f.title), ['Inner']);
  final source = (await AppDatabase.instance.getSources()).single;
  expect(source.folderId, folders.single.id);
});

test('import tolerates a leading BOM', () async {
  const xml = '\uFEFF<opml version="2.0"><body>'
      '<outline text="A" xmlUrl="https://a.example/feed"/>'
      '</body></opml>';
  final result = await OpmlService().importXml(xml);
  expect(result.added, hasLength(1));
});

test('import rejects non-OPML input without writing anything', () async {
  await expectLater(
      OpmlService().importXml('<html><body>hello</body></html>'),
      throwsFormatException);
  await expectLater(
      OpmlService().importXml('not xml at all'),
      throwsFormatException);
  expect(await AppDatabase.instance.getSources(), isEmpty);
  expect(await AppDatabase.instance.getFolders(), isEmpty);
});

test('import with no feeds creates nothing', () async {
  const xml = '<opml version="2.0"><body>'
      '<outline text="Empty folder"/></body></opml>';
  final result = await OpmlService().importXml(xml);
  expect(result.added, isEmpty);
  expect(result.skipped, 0);
  expect(await AppDatabase.instance.getFolders(), isEmpty);
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/opml_test.dart`
Expected: FAIL — `importXml` is not defined.

- [ ] **Step 3: Implement import in `lib/services/opml_service.dart`**

Add `OpmlImport` as above and implement `importXml`:

- Strip a leading `\uFEFF`.
- `XmlDocument.parse`; on parse failure throw `const FormatException('Not an OPML file')`.
- Find the first element whose local name is `body`; missing body throws the
  same `FormatException`.
- Read attributes case-insensitively with a helper:

```dart
static String? _attr(XmlElement e, String name) {
  for (final a in e.attributes) {
    if (a.name.local.toLowerCase() == name.toLowerCase()) return a.value;
  }
  return null;
}
```

- Load existing RSS URLs into a `Set<String>` (trimmed) and existing folders
  into a map of `title.toLowerCase()` → `Folder`.
- Walk `body`'s child elements whose local name is `outline`, carrying the
  nearest folder name (`String?`):
  - If `xmlUrl` is present and non-blank, it is a feed:
    - Skip (and count) when the trimmed URL is already in the set; otherwise
      add it to the set.
    - Folder name: the carried enclosing folder, else the first entry of the
      `category` attribute (split on `,`, take the first non-empty, split its
      path on `/` and take the last non-empty segment).
    - Title: `title`, else `text`, else the URL host, else the URL; trim and
      treat blank as absent.
    - Resolve the folder lazily through the lowercase map, creating it with
      `insertFolder` only when a feed actually needs it (so empty outlines
      create nothing).
    - Insert with `insertSource(Source(type: SourceType.rss, title: title,
      url: url, folderId: folderId, createdAt: now + index))`, incrementing
      `index` per insert. Add the returned source to `added`.
  - Otherwise it is a folder/container: recurse with its trimmed
    `title`/`text` when non-blank, else keep the carried folder name. Do not
    create a folder merely by entering an outline.
- Return `OpmlImport(added: added, skipped: skipped)`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/opml_test.dart`
Expected: PASS (all export and import tests).

- [ ] **Step 5: Analyze**

Run: `flutter analyze`
Expected: no issues.

- [ ] **Step 6: Commit**

```bash
git add lib/services/opml_service.dart test/opml_test.dart
git commit -m "OPML: import RSS subscriptions into folders"
```

---

### Task 3: Backup screen section

**Files:**
- Modify: `lib/screens/settings_screen.dart`
- Create: `test/opml_settings_test.dart`

**Interfaces:**
- Consumes: `OpmlService().createExport()`, `OpmlService().importXml(String)`, `OpmlImport.added`, `.skipped`; `SyncService.instance.syncSources(List<Source>)`; `Share.shareXFiles`.
- Produces: no new public API; the Backup screen shows the new section and buttons.

- [ ] **Step 1: Write the failing widget test**

Create `test/opml_settings_test.dart`:

```dart
import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/screens/settings_screen.dart';
import 'package:einkreader/services/archive_store.dart';
import 'package:einkreader/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    AppDatabase.instance.debugDatabasePath = p.join(
        Directory.systemTemp.createTempSync('einkreader_opml_set').path,
        'test.db');
    ArchiveStore.instance.debugConfigure(
        basePath:
            Directory.systemTemp.createTempSync('einkreader_opml_arch').path);
  });

  testWidgets('Backup offers OPML subscription import and export',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(),
        home: const SettingsScreen(section: SettingsSection.backup)));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.text('Subscriptions (OPML)'), findsOneWidget);
    expect(find.text('Export subscriptions'), findsOneWidget);
    expect(find.text('Import subscriptions'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `flutter test test/opml_settings_test.dart`
Expected: FAIL — the section and buttons are not found.

- [ ] **Step 3: Implement the Backup section**

In `lib/screens/settings_screen.dart`:

- Import `../services/opml_service.dart`.
- Add `final _opmlService = OpmlService();`,
  `bool _exportingOpml = false;`, `bool _importingOpml = false;`, and
  `bool get _opmlBusy => _exportingOpml || _importingOpml;`.
- Add `_exportOpml()`:
  - set `_exportingOpml`;
  - `final file = await _opmlService.createExport();`
  - if `file == null`: toast `No RSS feeds to export.` and stop;
  - otherwise `Share.shareXFiles([XFile(file.path)],
    subject: 'einkreader subscriptions', text: 'einkreader RSS subscriptions')`;
  - errors: `friendlyError(e, doing: 'exporting subscriptions')`;
  - reset the flag in `finally` when mounted.
- Add `_importOpml()`:
  - `FilePicker.platform.pickFiles(type: FileType.custom,
    allowedExtensions: ['opml', 'xml'])`; stop when cancelled;
  - read the path with `File(path).readAsString()`;
  - `final result = await _opmlService.importXml(xml);`
  - if `result.added.isEmpty && result.skipped == 0`, toast
    `No RSS feeds found in that file.`
  - else toast `Added N feed(s), skipped M already subscribed.` (singular
    `feed` when N == 1);
  - `unawaited(SyncService.instance.syncSources(result.added));`
  - `on FormatException`: toast
    `That file doesn't look like an OPML subscription list.`
  - other errors: `friendlyError(e, doing: 'importing subscriptions')`;
  - reset the flag in `finally` when mounted.
- In `_backupSection()`, after the existing backup-progress block, append:

```dart
const SizedBox(height: 24),
const Divider(),
const SizedBox(height: 12),
const Text('Subscriptions (OPML)',
    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
const SizedBox(height: 6),
const Text(
    "Move your RSS feeds to and from other reader apps. Folders are "
    "kept; X and Nostr sources aren't included.",
    style: TextStyle(fontSize: 14)),
const SizedBox(height: 12),
OutlinedButton.icon(
  icon: const Icon(Icons.upload_file),
  label: Text(_exportingOpml ? 'Exporting…' : 'Export subscriptions'),
  onPressed: _backupBusy || _opmlBusy ? null : _exportOpml,
),
const SizedBox(height: 8),
OutlinedButton.icon(
  icon: const Icon(Icons.file_open),
  label: Text(_importingOpml ? 'Importing…' : 'Import subscriptions'),
  onPressed: _backupBusy || _opmlBusy ? null : _importOpml,
),
```

- [ ] **Step 4: Run the widget test and analyze**

Run: `flutter test test/opml_settings_test.dart`
Expected: PASS.

Run: `flutter analyze`
Expected: no issues.

- [ ] **Step 5: Run the full suite**

Run: `flutter test`
Expected: PASS. Screenshot/golden tests stay skipped unless
`--dart-define=screenshots=true`; no Backup screenshot is captured, so no
PNG updates are expected. If a golden does report a diff, inspect it and
regenerate only if the Backup section is the cause.

- [ ] **Step 6: Commit**

```bash
git add lib/screens/settings_screen.dart test/opml_settings_test.dart
git commit -m "Settings: add OPML subscription import and export"
```

---

## Verification

- `flutter analyze` — clean.
- `flutter test` — full suite passes.
- Manual (optional, on a device): export a list, reimport it, and confirm
  folders are recreated and the second import reports skipped feeds.
