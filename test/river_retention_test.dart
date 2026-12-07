import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/models.dart';
import 'package:einkreader/services/archive_store.dart';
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

  group('archive mirrors', () {
    late Directory tempDir;
    late Source source;
    late Article article;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('river_mirror');
      ArchiveStore.instance.debugConfigure(basePath: tempDir.path);
      source = const Source(
        type: SourceType.rss,
        title: 'Alpha',
        url: 'https://a.example',
        createdAt: 0,
      );
      final date = DateTime(2026, 10, 5).millisecondsSinceEpoch;
      article = Article(
        sourceId: 1,
        guid: 'story',
        title: 'Story',
        url: 'https://a.example/story',
        publishedAt: date,
        createdAt: date,
      );
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    File mirrorFile() => File(
      p.join(
        tempDir.path,
        ArchiveStore.sourceDir(ArchiveStore.articleDate(article), source.title),
        '${ArchiveStore.dayStamp(ArchiveStore.articleDate(article))}-'
        '${ArchiveStore.slug(article.title)}.md',
      ),
    );

    test('deletes the mirror whose frontmatter matches the article', () async {
      final file = mirrorFile();
      await file.create(recursive: true);
      await file.writeAsString(
        '---\ntitle: "Story"\nsource: "Alpha"\n'
        'url: "https://a.example/story"\n---\n\nbody',
      );

      expect(
        await ArchiveStore.instance.deleteArticleMirror(
          source: source,
          article: article,
        ),
        isTrue,
      );
      expect(file.existsSync(), isFalse);
      expect(Directory(p.dirname(file.path)).existsSync(), isFalse);
    });

    test(
      'keeps a colliding mirror that belongs to a different article',
      () async {
        final file = mirrorFile();
        await file.create(recursive: true);
        const contents =
            '---\ntitle: "Story"\nsource: "Alpha"\n'
            'url: "https://a.example/other"\n---\n\nother body';
        await file.writeAsString(contents);

        expect(
          await ArchiveStore.instance.deleteArticleMirror(
            source: source,
            article: article,
          ),
          isFalse,
        );
        expect(file.existsSync(), isTrue);
        expect(await file.readAsString(), contents);
      },
    );

    test('matches the title when the article has no URL', () async {
      final file = mirrorFile();
      await file.create(recursive: true);
      await file.writeAsString('---\ntitle: "Story"\nurl: ""\n---\n\nbody');
      final noUrlArticle = Article(
        sourceId: article.sourceId,
        guid: article.guid,
        title: article.title,
        createdAt: article.createdAt,
        publishedAt: article.publishedAt,
      );

      expect(
        await ArchiveStore.instance.deleteArticleMirror(
          source: source,
          article: noUrlArticle,
        ),
        isTrue,
      );
      expect(file.existsSync(), isFalse);
    });

    test('keeps a mirror without frontmatter', () async {
      final file = mirrorFile();
      await file.create(recursive: true);
      const contents = '# Story\n\nbody';
      await file.writeAsString(contents);

      expect(
        await ArchiveStore.instance.deleteArticleMirror(
          source: source,
          article: article,
        ),
        isFalse,
      );
      expect(file.existsSync(), isTrue);
      expect(await file.readAsString(), contents);
    });

    test('returns false when the mirror is missing', () async {
      expect(
        await ArchiveStore.instance.deleteArticleMirror(
          source: source,
          article: article,
        ),
        isFalse,
      );
    });
  });
}
