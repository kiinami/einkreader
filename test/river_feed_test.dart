// The Feed tab is the river: `River.filter` only — no unread counts, no
// bold-new, no "Mark all as seen" bar. A waterline (a thin double rule with
// a right-aligned "NEW") marks where arrivals since the last visit end; once
// every new article has been shown, an ambient closure line replaces it.
import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/models.dart';
import 'package:einkreader/screens/home_screen.dart';
import 'package:einkreader/services/river_session.dart';
import 'package:einkreader/services/sync_service.dart';
import 'package:einkreader/theme.dart';
import 'package:einkreader/widgets/article_feed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = AppDatabase.instance;
  final hour = 3600 * 1000;
  final day = 24 * hour;
  final minute = 60 * 1000;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    SyncService.instance.autoSyncOnLaunch = false;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await db.debugReset();
    db.debugDatabasePath = p.join(
        Directory.systemTemp.createTempSync('einkreader_river_feed').path,
        'test.db');
  });

  Future<void> settle(WidgetTester tester) async {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  Future<Source> addSource(String title, {int lifespanSecs = 259200}) =>
      db.insertSource(Source(
          type: SourceType.rss,
          title: title,
          url: 'https://$title.example',
          createdAt: 0,
          lifespanSecs: lifespanSecs));

  Future<void> addArticle(Source source, String title,
      {required int at, int read = 0, int readLater = 0}) async {
    await db.insertArticleIfNew(Article(
      sourceId: source.id!,
      guid: 'guid-$title',
      title: title,
      contentMarkdown: 'Body',
      publishedAt: at,
      createdAt: at,
      fetched: 1,
      read: read,
      readLater: readLater,
    ));
  }

  /// The closure phrase the app picks for this time of day.
  String closurePhrase() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'A quiet morning.';
    if (hour < 18) return 'The current is still.';
    return 'A peaceful evening.';
  }

  testWidgets('the feed lists only the river and shows no counts',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await tester.runAsync(() async {
      final alpha = await addSource('Alpha');
      await addArticle(alpha, 'Live', at: now - hour);
      await addArticle(alpha, 'Old', at: now - 10 * day); // past 3d lifespan
      await addArticle(alpha, 'Finished', at: now - 2 * hour, read: 1);
      final beta = await addSource('Beta');
      await addArticle(beta, 'Saved', at: now - 2 * hour, readLater: 1);
    });

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(), home: const HomeScreen()));
    await settle(tester);

    expect(find.text('Live'), findsWidgets);
    expect(find.text('Old'), findsNothing);
    expect(find.text('Finished'), findsNothing);
    expect(find.text('Saved'), findsNothing);
    // No bare counts on the chips (or anywhere in the feed).
    expect(find.textContaining(RegExp(r'^\d+$')), findsNothing);
    expect(find.textContaining('new article'), findsNothing);
    expect(find.text('Mark all as seen'), findsNothing);
  });

  Article make(int id, String title, int at) => Article(
        id: id,
        sourceId: 1,
        guid: 'guid-$id',
        title: title,
        createdAt: at,
        publishedAt: at,
        fetched: 1,
      );

  Widget feed(ArticleFeed widget) => MaterialApp(
        theme: buildEinkTheme(),
        home: Scaffold(body: widget),
      );

  testWidgets('ArticleFeed draws NEW at the waterline boundary',
      (tester) async {
    final articles = [make(1, 'Fresh', 300), make(2, 'Older', 100)];

    // Anchor between them: NEW separates the newer from the older.
    await tester.pumpWidget(feed(ArticleFeed(
      articles: articles,
      waterlineAnchorAt: 150,
      emptyMessage: 'empty',
      onChanged: () {},
    )));
    await tester.pumpAndSettle();
    final freshY = tester.getTopLeft(find.text('Fresh')).dy;
    final olderY = tester.getTopLeft(find.text('Older')).dy;
    final newY = tester.getTopLeft(find.text('NEW')).dy;
    expect(newY, greaterThan(freshY));
    expect(newY, lessThan(olderY));

    // Every article newer than the anchor: NEW sits below the last row.
    await tester.pumpWidget(feed(ArticleFeed(
      articles: articles,
      waterlineAnchorAt: 50,
      emptyMessage: 'empty',
      onChanged: () {},
    )));
    await tester.pumpAndSettle();
    final olderY2 = tester.getTopLeft(find.text('Older')).dy;
    final newY2 = tester.getTopLeft(find.text('NEW')).dy;
    expect(newY2, greaterThan(olderY2));

    // Nothing newer than the anchor: no waterline at all.
    await tester.pumpWidget(feed(ArticleFeed(
      articles: articles,
      waterlineAnchorAt: 350,
      emptyMessage: 'empty',
      onChanged: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('NEW'), findsNothing);
  });

  testWidgets('ArticleFeed renders the closure instead of the waterline',
      (tester) async {
    await tester.pumpWidget(feed(ArticleFeed(
      articles: [make(1, 'Fresh', 300), make(2, 'Older', 100)],
      waterlineAnchorAt: 150,
      closureMessage: 'The current is quiet.',
      emptyMessage: 'empty',
      onChanged: () {},
    )));
    await tester.pumpAndSettle();

    expect(find.text('The current is quiet.'), findsOneWidget);
    expect(find.text('NEW'), findsNothing);
    final freshY = tester.getTopLeft(find.text('Fresh')).dy;
    final olderY = tester.getTopLeft(find.text('Older')).dy;
    final phraseY = tester.getTopLeft(find.text('The current is quiet.')).dy;
    expect(phraseY, greaterThan(freshY));
    expect(phraseY, lessThan(olderY));
  });

  testWidgets('closure appears once every new article has been shown',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await tester.runAsync(() async {
      final source = await addSource('Alpha');
      await addArticle(source, 'Only', at: now - 10 * minute);
    });
    // Last visit an hour ago: this one article is new and on screen at once.
    SharedPreferences.setMockInitialValues({RiverSession.pauseKey: now - hour});

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(),
        home: const HomeScreen(key: ValueKey('one-new'))));
    await settle(tester);

    expect(find.text('Only'), findsWidgets);
    expect(find.text('NEW'), findsNothing);
    expect(find.text(closurePhrase()), findsOneWidget);
  });

  testWidgets('the closure waits until every new article has been shown',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await tester.runAsync(() async {
      final source = await addSource('Alpha');
      for (var i = 0; i < 40; i++) {
        await addArticle(source, 'Story $i',
            at: now - 10 * minute + i * 1000);
      }
    });
    SharedPreferences.setMockInitialValues({RiverSession.pauseKey: now - hour});

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(),
        home: const HomeScreen(key: ValueKey('many-new'))));
    await settle(tester);

    // Not every new article has been shown yet: still the waterline, not
    // the closure.
    expect(find.text(closurePhrase()), findsNothing);

    // Scroll to the oldest so every row has been on screen.
    await tester.scrollUntilVisible(
      find.text('Story 0'),
      400,
      scrollable: find
          .descendant(
              of: find.byType(ArticleFeed), matching: find.byType(Scrollable))
          .first,
    );
    await settle(tester);
    expect(find.text(closurePhrase()), findsOneWidget);
  });

  testWidgets('a selected source with an empty river keeps its chip',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await tester.runAsync(() async {
      final alpha = await addSource('Alpha');
      await addArticle(alpha, 'Live', at: now - hour);
      final beta = await addSource('Beta');
      await addArticle(beta, 'Ancient', at: now - 10 * day);
    });
    SharedPreferences.setMockInitialValues({RiverSession.pauseKey: now - hour});

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(),
        home: const HomeScreen(key: ValueKey('empty-river'))));
    await settle(tester);

    await tester.tap(find.text('Beta'));
    await settle(tester);

    // The chip stays (it is structural, not derived from the river) and
    // stays selected — no fallback to All just because its river emptied.
    expect(find.text('Beta'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Beta')).style?.color, Colors.white);
    expect(find.text('Live'), findsNothing);
    // Its river is empty, and there is nothing new: the closure phrase.
    expect(find.text(closurePhrase()), findsOneWidget);
  });

  testWidgets('the closure follows the current filter, not the whole river',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await tester.runAsync(() async {
      final alpha = await addSource('Alpha');
      // More new rows than fit on screen, so they cannot all be shown.
      for (var i = 0; i < 20; i++) {
        await addArticle(alpha, 'New $i', at: now - 10 * minute + i * 1000);
      }
      final beta = await addSource('Beta');
      await addArticle(beta, 'Ancient but live', at: now - 2 * hour);
    });
    SharedPreferences.setMockInitialValues({RiverSession.pauseKey: now - hour});

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(),
        home: const HomeScreen(key: ValueKey('filtered-closure'))));
    await settle(tester);

    // All: not every new article has been shown yet, so no closure.
    expect(find.text(closurePhrase()), findsNothing);

    // Beta has nothing new: its closure sits at the top of its feed, even
    // though Alpha still has unshown arrivals.
    await tester.tap(find.text('Beta').first);
    await settle(tester);
    expect(find.text(closurePhrase()), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(closurePhrase())).dy,
      lessThan(tester.getTopLeft(find.text('Ancient but live')).dy),
    );

    // Alpha still has unshown new articles: no closure, the waterline rules.
    await tester.tap(find.text('Alpha').first);
    await settle(tester);
    expect(find.text(closurePhrase()), findsNothing);
  });

  testWidgets('a half-read article past its lifespan stays in the river',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await tester.runAsync(() async {
      final alpha = await addSource('Alpha');
      await addArticle(alpha, 'Half', at: now - 10 * day);
      final half = (await db.getArticles()).firstWhere((a) => a.title == 'Half');
      await db.saveScrollPosition(half.id!, 100);
    });

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(), home: const HomeScreen()));
    await settle(tester);

    // Once in Resume reading, once in the river feed below it.
    expect(find.text('RESUME READING'), findsOneWidget);
    expect(find.text('Half'), findsNWidgets(2));
  });

  testWidgets('the river empty and no anchor shows the existing empty state',
      (tester) async {
    await tester.runAsync(() => addSource('Alpha')); // configured, nothing in river

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(), home: const HomeScreen()));
    await settle(tester);

    expect(find.textContaining('No articles yet'), findsOneWidget);
  });
}
