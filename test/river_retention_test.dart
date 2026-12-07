import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = AppDatabase.instance;

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    await db.debugReset();
    db.debugDatabasePath = p.join(
      Directory.systemTemp.createTempSync('river_retention').path,
      'test.db',
    );
  });

  tearDown(() async {
    await db.debugReset();
  });

  test('a discarded guid never comes back from the same source', () async {
    final source = await db.insertSource(
      Source(
        type: SourceType.rss,
        title: 'Alpha',
        url: 'https://a.example',
        createdAt: 0,
      ),
    );
    await db.insertArticleIfNew(
      Article(
        sourceId: source.id!,
        guid: 'g1',
        title: 'Old',
        url: 'https://a.example/1',
        createdAt: 1,
      ),
    );
    final old = (await db.getArticles()).single;

    expect(await db.discardArticles([old]), 1);
    expect(await db.getArticles(), isEmpty);
    expect(await db.articleExists(sourceId: source.id!, guid: 'g1'), isTrue);
    expect(
      await db.insertArticleIfNew(
        Article(
          sourceId: source.id!,
          guid: 'g1',
          title: 'Old again',
          url: 'https://a.example/1',
          createdAt: 2,
        ),
      ),
      isFalse,
    );
  });

  test('the same url from another source is a new arrival', () async {
    final alpha = await db.insertSource(
      Source(
        type: SourceType.rss,
        title: 'Alpha',
        url: 'https://a.example',
        createdAt: 0,
      ),
    );
    final beta = await db.insertSource(
      Source(
        type: SourceType.rss,
        title: 'Beta',
        url: 'https://b.example',
        createdAt: 0,
      ),
    );
    await db.insertArticleIfNew(
      Article(
        sourceId: alpha.id!,
        guid: 'g1',
        title: 'Story',
        url: 'https://story.example/1',
        createdAt: 1,
      ),
    );
    final old = (await db.getArticles()).single;

    expect(await db.discardArticles([old]), 1);
    expect(
      await db.insertArticleIfNew(
        Article(
          sourceId: beta.id!,
          guid: 'g1',
          title: 'Story again',
          url: 'https://story.example/1',
          createdAt: 2,
        ),
      ),
      isTrue,
    );
    expect(await db.getArticles(), hasLength(1));
  });

  test('deleting a source removes its tombstones', () async {
    final source = await db.insertSource(
      Source(
        type: SourceType.rss,
        title: 'Alpha',
        url: 'https://a.example',
        createdAt: 0,
      ),
    );
    await db.insertArticleIfNew(
      Article(
        sourceId: source.id!,
        guid: 'g1',
        title: 'Old',
        url: 'https://a.example/1',
        createdAt: 1,
      ),
    );
    final old = (await db.getArticles()).single;
    await db.discardArticles([old]);

    expect(
      await db.isArticleDiscarded(sourceId: source.id!, guid: 'g1'),
      isTrue,
    );
    await db.deleteSource(source.id!);

    expect(
      await db.isArticleDiscarded(sourceId: source.id!, guid: 'g1'),
      isFalse,
    );
  });
}
