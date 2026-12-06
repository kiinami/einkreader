// Upgrade-path tests: a database created by an OLD app version must migrate
// to the current schema with every source, article and highlight intact.
// Regression for the v0.2.0 lockout: the v8 step created the outbox table
// from a shared constant that v10 had since changed to include kind/payload,
// so upgrading from schema ≤7 hit "duplicate column name: kind", the
// migration transaction rolled back, and the app could not open the (fully
// intact) database — looking like total data loss.
import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Creates a database file with the exact schema an old version shipped.
Future<String> _legacyDb(int version, Directory dir) async {
  final path = p.join(dir.path, 'v$version.db');
  final db = await databaseFactory.openDatabase(path,
      options: OpenDatabaseOptions(
        version: version,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE sources (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              type TEXT NOT NULL,
              title TEXT NOT NULL,
              url TEXT NOT NULL,
              description TEXT,
              folder_id INTEGER,
              created_at INTEGER NOT NULL,
              UNIQUE(type, url)
            )
          ''');
          await db.execute('''
            CREATE TABLE folders (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT NOT NULL,
              created_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE articles (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              source_id INTEGER NOT NULL,
              guid TEXT NOT NULL,
              title TEXT NOT NULL,
              author TEXT,
              url TEXT,
              published_at INTEGER,
              summary TEXT,
              content_markdown TEXT,
              url_key TEXT,
              fetched INTEGER NOT NULL DEFAULT 0,
              read INTEGER NOT NULL DEFAULT 0,
              read_later INTEGER NOT NULL DEFAULT 0,
              favorite INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL,
              scroll_position REAL NOT NULL DEFAULT 0,
              scrolled_at INTEGER,
              via_article_id INTEGER,
              UNIQUE(source_id, guid)
            )
          ''');
          await db.execute('''
            CREATE TABLE highlights (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              article_id INTEGER NOT NULL,
              text TEXT NOT NULL,
              created_at INTEGER NOT NULL
            )
          ''');
          if (version >= 8) {
            // The outbox as 0.1.15 actually created it (no kind/payload).
            await db.execute('''
              CREATE TABLE outbox (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                text TEXT NOT NULL,
                quote_tweet_id TEXT,
                created_at INTEGER NOT NULL,
                attempts INTEGER NOT NULL DEFAULT 0,
                last_error TEXT
              )
            ''');
          }
        },
      ));
  await db.insert('sources', {
    'type': 'rss',
    'title': 'My Feed',
    'url': 'https://feed.example',
    'created_at': 1,
  });
  await db.insert('articles', {
    'source_id': 1,
    'guid': 'a1',
    'title': 'Old Article',
    'content_markdown': 'body',
    'fetched': 1,
    'created_at': 1,
  });
  await db.insert('highlights', {
    'article_id': 1,
    'text': 'an old highlight',
    'created_at': 1,
  });
  await db.close();
  return path;
}

/// Creates a minimal frozen v17 subset — the columns and tables the v18
/// step touches — holding data from both a kept feature (RSS) and the
/// removed ones (email inbox, shares, contacts, the Nostr caches) plus tweet
/// and legacy outbox rows. It is not the exact full v17 schema.
Future<String> _v17Db(Directory dir) async {
  final path = p.join(dir.path, 'v17.db');
  final db = await databaseFactory.openDatabase(path,
      options: OpenDatabaseOptions(
        version: 17,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE sources (id INTEGER PRIMARY KEY AUTOINCREMENT, type TEXT NOT NULL,
              title TEXT NOT NULL, url TEXT NOT NULL, description TEXT, folder_id INTEGER,
              profile_id TEXT NOT NULL DEFAULT 'default', created_at INTEGER NOT NULL,
              UNIQUE(type, url, profile_id))
          ''');
          await db.execute('''
            CREATE TABLE articles (id INTEGER PRIMARY KEY AUTOINCREMENT, source_id INTEGER NOT NULL,
              guid TEXT NOT NULL, title TEXT NOT NULL, content_markdown TEXT,
              fetched INTEGER NOT NULL DEFAULT 0, read INTEGER NOT NULL DEFAULT 0,
              read_later INTEGER NOT NULL DEFAULT 0, favorite INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL)
          ''');
          await db.execute('''
            CREATE TABLE highlights (id INTEGER PRIMARY KEY AUTOINCREMENT, article_id INTEGER NOT NULL,
              text TEXT NOT NULL, comment TEXT, shared INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL)
          ''');
          await db.execute('''
            CREATE TABLE outbox (id INTEGER PRIMARY KEY AUTOINCREMENT,
              kind TEXT NOT NULL DEFAULT 'tweet', text TEXT NOT NULL, quote_tweet_id TEXT,
              payload TEXT, created_at INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
              last_error TEXT, held INTEGER NOT NULL DEFAULT 0)
          ''');
          await db.execute('''
            CREATE TABLE shares (id INTEGER PRIMARY KEY AUTOINCREMENT, highlight_id INTEGER NOT NULL,
              medium TEXT NOT NULL, recipient TEXT, ref TEXT, created_at INTEGER NOT NULL)
          ''');
          await db.execute('''
            CREATE TABLE contacts (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
              channel TEXT NOT NULL DEFAULT 'email', address TEXT NOT NULL, created_at INTEGER NOT NULL)
          ''');
          await db.execute('''
            CREATE TABLE nostr_events (id TEXT PRIMARY KEY, kind INTEGER NOT NULL,
              pubkey TEXT NOT NULL, created_at INTEGER NOT NULL, json TEXT NOT NULL)
          ''');
          await db.execute('''
            CREATE TABLE nostr_profiles (pubkey TEXT PRIMARY KEY, json TEXT NOT NULL,
              fetched_at INTEGER NOT NULL)
          ''');
        },
      ));
  await db.insert('sources', {
    'id': 1,
    'type': 'rss',
    'title': 'RSS',
    'url': 'https://rss',
    'created_at': 1,
  });
  await db.insert('sources', {
    'id': 2,
    'type': 'email',
    'title': 'Inbox',
    'url': 'local:email',
    'created_at': 1,
  });
  await db.insert('articles', {
    'id': 1,
    'source_id': 1,
    'guid': 'a1',
    'title': 'Kept article',
    'created_at': 1,
  });
  await db.insert('articles', {
    'id': 2,
    'source_id': 2,
    'guid': 'm1',
    'title': 'Inbox message',
    'created_at': 1,
  });
  await db.insert('highlights', {
    'id': 1,
    'article_id': 1,
    'text': 'kept highlight',
    'created_at': 1,
  });
  await db.insert('highlights', {
    'id': 2,
    'article_id': 2,
    'text': 'inbox highlight',
    'created_at': 1,
  });
  await db.insert('shares', {
    'highlight_id': 1,
    'medium': 'email',
    'created_at': 1,
  });
  await db.insert('contacts', {
    'name': 'Someone',
    'address': 'someone@example.com',
    'created_at': 1,
  });
  await db.insert('nostr_events', {
    'id': 'e1',
    'kind': 1,
    'pubkey': 'p1',
    'created_at': 1,
    'json': '{}',
  });
  await db.insert('nostr_profiles', {
    'pubkey': 'p1',
    'json': '{}',
    'fetched_at': 1,
  });
  await db.insert('outbox', {
    'kind': 'tweet',
    'text': 'kept tweet',
    'created_at': 1,
  });
  await db.insert('outbox', {
    'kind': 'nostr',
    'text': 'legacy nostr event',
    'created_at': 2,
  });
  await db.close();
  return path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  for (final fromVersion in [7, 8]) {
    test('upgrade from schema v$fromVersion keeps all data', () async {
      final dir =
          Directory.systemTemp.createTempSync('einkreader_migration');
      final path = await _legacyDb(fromVersion, dir);

      final app = AppDatabase.instance;
      await app.debugReset();
      app.debugDatabasePath = path;

      // Opening runs the migrations; the old data must all still be there.
      final sources = await app.getSources();
      expect(sources.map((s) => s.title), ['My Feed']);
      expect((await app.getArticles()).map((a) => a.title), ['Old Article']);
      expect((await app.getHighlights()).map((h) => h.text),
          ['an old highlight']);

      // And the new tables/columns work end-to-end.
      await app.insertOutboxItem(const OutboxItem(
          kind: 'tweet', text: 'queued', payload: '{}', createdAt: 2));
      expect((await app.outboxItems()).single.kind, 'tweet');
      // v12: sources were rebuilt with profile_id — legacy rows landed in
      // the 'default' profile with their ids (and articles) intact, and
      // another profile can now hold the same feed url.
      expect(app.activeProfile, 'default');
      final legacySources = await app.getSources();
      expect(legacySources, isNotEmpty);
      app.activeProfile = 'other';
      expect(await app.getSources(), isEmpty);
      final copy = await app.insertSource(Source(
          type: legacySources.first.type,
          title: 'copy',
          url: legacySources.first.url,
          createdAt: 99));
      expect(copy.id, isNot(legacySources.first.id),
          reason: 'same url allowed in a different profile');
      app.activeProfile = 'default';
      await app.debugReset();
    });
  }

  test('upgrade from schema v17 clears the removed features', () async {
    final dir = Directory.systemTemp.createTempSync('einkreader_migration');
    final path = await _v17Db(dir);

    final app = AppDatabase.instance;
    await app.debugReset();
    app.debugDatabasePath = path;
    await app.database; // runs v17 -> v18
    await app.close();
    final db = await databaseFactory.openDatabase(path);

    expect((await db.query('sources', where: "type = 'email'")), isEmpty);
    // Checked against the fixture's own rows: a query that finds the email
    // source first would pass vacuously once that source is gone.
    expect(await db.query('articles', columns: ['id']),
        [<String, Object?>{'id': 1}],
        reason: "only the RSS article may stay; inbox message 'm1' is gone");
    final rss = await db.query('sources', where: "type = 'rss'");
    expect(rss, hasLength(1), reason: 'unrelated library data may stay');
    // The deleted inbox article's highlight goes with it; the RSS one stays.
    expect((await db.query('highlights', columns: ['id', 'text'])), [
      <String, Object?>{'id': 1, 'text': 'kept highlight'},
    ]);
    for (final table in [
      'shares',
      'contacts',
      'nostr_events',
      'nostr_profiles'
    ]) {
      final info = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
          [table]);
      expect(info, isEmpty, reason: '$table should be dropped');
    }
    final outbox = await db.query('outbox');
    expect(outbox.map((r) => r['kind']), ['tweet']);

    await db.close();
    await app.debugReset();
  });
}
