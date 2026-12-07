// Database tests for the profile namespace and the pre-river breaking reset.
import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Creates a v17 fixture with RSS data and pre-river tables (including shares)
/// so the upgrade test verifies the reset removes objects generically.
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

  test('sources with the same URL can exist in different profiles', () async {
    final dir = Directory.systemTemp.createTempSync('einkreader_migration');
    final app = AppDatabase.instance;
    await app.debugReset();
    app.activeProfile = 'default';
    app.debugDatabasePath = p.join(dir.path, 'profiles.db');

    final original = await app.insertSource(const Source(
      type: SourceType.rss,
      title: 'Original',
      url: 'https://feed.example',
      createdAt: 1,
    ));
    app.activeProfile = 'other';
    final copy = await app.insertSource(const Source(
      type: SourceType.rss,
      title: 'Copy',
      url: 'https://feed.example',
      createdAt: 2,
    ));
    expect(copy.id, isNot(original.id));
    expect((await app.getSources()).map((source) => source.title), ['Copy']);

    app.activeProfile = 'default';
    expect((await app.getSources()).map((source) => source.title), ['Original']);
    await app.debugReset();
  });

  test('source lifespan updates are scoped to the active profile', () async {
    final dir = Directory.systemTemp.createTempSync('einkreader_migration');
    final app = AppDatabase.instance;
    await app.debugReset();
    app.activeProfile = 'default';
    app.debugDatabasePath = p.join(dir.path, 'lifespan.db');

    final original = await app.insertSource(const Source(
      type: SourceType.rss,
      title: 'Original',
      url: 'https://feed.example',
      createdAt: 1,
    ));
    app.activeProfile = 'other';
    await app.insertSource(const Source(
      type: SourceType.rss,
      title: 'Copy',
      url: 'https://feed.example',
      createdAt: 2,
    ));

    app.activeProfile = 'default';
    await app.updateSourceLifespan(original.id!, 0);
    expect((await app.getSources()).single.lifespanSecs, 0);
    app.activeProfile = 'other';
    await app.updateSourceLifespan(original.id!, 604800);
    expect((await app.getSources()).single.lifespanSecs, 259200);

    app.activeProfile = 'default';
    await app.debugReset();
  });

  test('saved-links source keeps articles forever', () async {
    final dir = Directory.systemTemp.createTempSync('einkreader_migration');
    final app = AppDatabase.instance;
    await app.debugReset();
    app.activeProfile = 'default';
    app.debugDatabasePath = p.join(dir.path, 'saved-links.db');

    expect((await app.ensureSavedLinksSource()).lifespanSecs, 0);

    await app.debugReset();
  });

  test('upgrading from a pre-river database wipes it', () async {
    final dir = Directory.systemTemp.createTempSync('einkreader_migration');
    final path = await _v17Db(dir);

    final app = AppDatabase.instance;
    await app.debugReset();
    app.debugDatabasePath = path;
    await app.database; // runs the wipe
    await app.close();
    final db = await databaseFactory.openDatabase(path);

    expect(await db.query('sources'), isEmpty);
    expect(await db.query('articles'), isEmpty);
    expect(await db.query('highlights'), isEmpty);
    final columns = await db.rawQuery('PRAGMA table_info(sources)');
    expect(columns.any((r) => r['name'] == 'lifespan_secs'), isTrue);
    expect(
        await db.rawQuery("SELECT name FROM sqlite_master "
            "WHERE type = 'table' AND name = 'discarded_articles'"),
        hasLength(1));
    expect(
        await db.rawQuery("SELECT name FROM sqlite_master "
            "WHERE type = 'table' AND name = 'shares'"),
        isEmpty);

    await db.close();
    await app.debugReset();
  });
}
