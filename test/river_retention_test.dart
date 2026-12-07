import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/models.dart';
import 'package:einkreader/services/archive_store.dart';
import 'package:einkreader/services/sync_service.dart';
import 'package:einkreader/services/twitter_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

    expect((await db.discardArticles([old])).map((a) => a.id), [old.id]);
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

    expect((await db.discardArticles([old])).map((a) => a.id), [old.id]);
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

  group('retention', () {
    late Directory tempDir;
    late SyncService sync;
    final now = DateTime(2026, 12, 7, 12);

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('river_retention');
      ArchiveStore.instance.debugConfigure(basePath: tempDir.path);
      sync = SyncService.forTest(
        http: MockClient((_) async => http.Response('no', 404)),
        twitter: TwitterService(
          client: MockClient((_) async => http.Response('no', 404)),
          accessToken: () async => 'tok',
        ),
      );
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Future<Source> sourceAt(String title, {int lifespanSecs = 259200}) =>
        db.insertSource(Source(
          type: SourceType.rss,
          title: title,
          url: 'https://${title.toLowerCase()}.example/feed',
          createdAt: 0,
          lifespanSecs: lifespanSecs,
        ));

    Future<Article> add(Source source, String guid,
        {int read = 0,
        int readLater = 0,
        int favorite = 0,
        int? readAt,
        String? content}) async {
      await db.insertArticleIfNew(Article(
        sourceId: source.id!,
        guid: guid,
        title: 'Article $guid',
        url: 'https://${source.title.toLowerCase()}.example/$guid',
        createdAt:
            now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
        contentMarkdown: content ??
            '![x](eink-img://2026/${source.title.toLowerCase()}/images/$guid.jpg'
            '#https://cdn/x)',
        fetched: 1,
        read: read,
        readLater: readLater,
        favorite: favorite,
        readAt: readAt,
      ));
      return (await db.getArticles()).firstWhere((a) => a.guid == guid);
    }

    test('purges only unread, untouched articles past the lifespan', () async {
      final source = await sourceAt('Alpha', lifespanSecs: 3600);
      // All created 2 hours ago, content referencing the same mirror/images.
      final plain = await add(source, 'plain');
      await db.markArticlesSeen([plain.id!]); // seen is not read: still gone
      await add(source, 'read', read: 1);
      await add(source, 'saved', readLater: 1);
      await add(source, 'favorite', favorite: 1);
      final highlighted = await add(source, 'highlighted');
      await db.insertHighlight(Highlight(
          articleId: highlighted.id!, text: 'kept', createdAt: 1));
      final half = await add(source, 'half');
      await db.saveScrollPosition(half.id!, 100);
      // read = 0 but read_at set (e.g. an undone read): still exempt.
      await add(source, 'unreadWithReadAt',
          readAt: now.millisecondsSinceEpoch);

      expect(await sync.discardExpiredArticles(now: now), 1);
      final guids = (await db.getArticles()).map((a) => a.guid).toSet();
      expect(
        guids,
        {'read', 'saved', 'favorite', 'highlighted', 'half', 'unreadWithReadAt'},
      );
      expect(
        await db.isArticleDiscarded(sourceId: source.id!, guid: 'plain'),
        isTrue,
      );
    });

    test('a row touched after selection survives the discard', () async {
      final source = await sourceAt('Alpha', lifespanSecs: 3600);
      await add(source, 'plain');
      final opened = await add(source, 'opened');
      final read = await add(source, 'read');
      final saved = await add(source, 'saved');
      final favorite = await add(source, 'favorite');
      final highlighted = await add(source, 'highlighted');
      final halfRead = await add(source, 'half');
      // The purge selects its batch first...
      final batch = await db.expiredArticles(nowMs: now.millisecondsSinceEpoch);
      expect(batch.map((a) => a.guid).toSet(), {
        'plain',
        'opened',
        'read',
        'saved',
        'favorite',
        'highlighted',
        'half',
      });

      // ...then the reader acts on them before the delete transaction runs.
      await db.markArticleRead(read.id!);
      await db.setReadLater(saved.id!, true);
      await db.setFavorite(favorite.id!, true);
      await db.insertHighlight(Highlight(
          articleId: highlighted.id!, text: 'kept', createdAt: 1));
      await db.saveScrollPosition(halfRead.id!, 10);

      final deleted =
          await db.discardArticles(batch, openArticleId: opened.id);
      expect(deleted.map((a) => a.guid), ['plain']);
      expect(
        (await db.getArticles()).map((a) => a.guid).toSet(),
        {'opened', 'read', 'saved', 'favorite', 'highlighted', 'half'},
      );
      // Only a row that was actually deleted gets a tombstone.
      expect(
        await db.isArticleDiscarded(sourceId: source.id!, guid: 'plain'),
        isTrue,
      );
      expect(
        await db.isArticleDiscarded(sourceId: source.id!, guid: 'opened'),
        isFalse,
      );
    });

    test('a discarded article leaves the search index', () async {
      final source = await sourceAt('Alpha', lifespanSecs: 3600);
      await add(source, 'ftsneedle', content: 'the ftsneedle body');
      await db.buildSearchIndex();
      final sqlite = await db.database;
      Future<int> indexed() async => (await sqlite.rawQuery(
              'SELECT rowid FROM articles_fts WHERE articles_fts MATCH ?',
              ['ftsneedle*']))
          .length;

      expect(await indexed(), 1);
      expect((await db.search('ftsneedle')).articles, hasLength(1));

      expect(await sync.discardExpiredArticles(now: now), 1);

      expect(await indexed(), 0);
      expect((await db.search('ftsneedle')).articles, isEmpty);
    });

    test('per-source lifespan and forever are honoured', () async {
      final alpha = await sourceAt('Alpha', lifespanSecs: 3600);
      final beta = await sourceAt('Beta', lifespanSecs: 604800);
      final gamma = await sourceAt('Gamma', lifespanSecs: 0);
      await add(alpha, 'a');
      await add(beta, 'b');
      await add(gamma, 'g');

      expect(await sync.discardExpiredArticles(now: now), 1);
      expect((await db.getArticles()).map((a) => a.guid).toSet(), {'b', 'g'});
    });

    test('an image shared with a kept article is not deleted', () async {
      final source = await sourceAt('Alpha', lifespanSecs: 3600);
      await add(source, 'plain',
          content: '![shared](eink-img://2026/alpha/images/shared.jpg'
              '#https://cdn/shared)\n\n'
              '![own](eink-img://2026/alpha/images/own.jpg#https://cdn/own)');
      await add(source, 'read',
          read: 1,
          content: '![shared](eink-img://2026/alpha/images/shared.jpg'
              '#https://cdn/shared)');
      final sharedFile = File(p.join(
          tempDir.path, '2026', 'alpha', 'images', 'shared.jpg'));
      final ownFile = File(
          p.join(tempDir.path, '2026', 'alpha', 'images', 'own.jpg'));
      await sharedFile.parent.create(recursive: true);
      await sharedFile.writeAsString('shared');
      await ownFile.writeAsString('own');

      expect(await sync.discardExpiredArticles(now: now), 1);
      expect(sharedFile.existsSync(), isTrue);
      expect(ownFile.existsSync(), isFalse);
    });

    test('a full sync discards expired articles', () async {
      // Seed one expired unread article with fetched: 1 and a source whose
      // lifespan is 1h; no feed refresh can happen (the MockClient 404s).
      final source = await sourceAt('Alpha', lifespanSecs: 3600);
      await add(source, 'expired');

      await sync.syncAll();

      expect(await db.getArticles(), isEmpty);
    });

    test('the open article is never discarded', () async {
      final source = await sourceAt('Alpha', lifespanSecs: 3600);
      final open = await add(source, 'open');
      sync.openArticleId = open.id;
      expect(await sync.discardExpiredArticles(now: now), 0);
      expect((await db.getArticles()).map((a) => a.guid), contains('open'));
    });

    test('deletes the mirror and tombstones the discarded article', () async {
      final source = await sourceAt('Alpha', lifespanSecs: 3600);
      final plain = await add(source, 'plain');
      final file = File(p.join(
        tempDir.path,
        ArchiveStore.sourceDir(ArchiveStore.articleDate(plain), source.title),
        '${ArchiveStore.dayStamp(ArchiveStore.articleDate(plain))}-'
        '${ArchiveStore.slug(plain.title)}.md',
      ));
      await file.create(recursive: true);
      await file.writeAsString(
        '---\ntitle: "Article plain"\nsource: "Alpha"\n'
        'url: "https://alpha.example/plain"\n---\n\nbody',
      );

      expect(await sync.discardExpiredArticles(now: now), 1);
      expect(file.existsSync(), isFalse);
      expect(
        await ArchiveStore.instance.deleteArticleMirror(
          source: source,
          article: plain,
        ),
        isFalse,
      );
    });
  });
}
