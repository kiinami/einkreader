// The Read tab lists articles by when they were read, not by publication
// date — and day headers follow the reading time too. A starred-but-unread
// article has no home outside the river, so it appears under ★ Favorites.
import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/models.dart';
import 'package:einkreader/screens/home_screen.dart';
import 'package:einkreader/services/sync_service.dart';
import 'package:einkreader/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase.instance;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    SyncService.instance.autoSyncOnLaunch = false;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    db.debugDatabasePath = p.join(
        Directory.systemTemp.createTempSync('einkreader_readorder').path,
        'test.db');
    final source = await db.insertSource(Source(
        type: SourceType.rss, title: 'Feed', url: 'https://x', createdAt: 0));
    final now = DateTime.now();
    Future<void> add(String title, DateTime published, DateTime? readAt) =>
        db.insertArticleIfNew(Article(
          sourceId: source.id!,
          guid: title,
          title: title,
          contentMarkdown: 'Body',
          publishedAt: published.millisecondsSinceEpoch,
          createdAt: 0,
          fetched: 1,
          read: 1,
          readAt: readAt?.millisecondsSinceEpoch,
        ));
    // Published long ago, read just now → first, under Today.
    await add('Old essay read today', DateTime(2020, 1, 1), now);
    // Published yesterday, read an hour before the old essay.
    await add('Fresh news read earlier',
        now.subtract(const Duration(days: 1)),
        now.subtract(const Duration(hours: 1)));
    // A starred article that hasn't been read yet: the river leaves it out
    // (it's favorited) and "All" lists only read articles, so ★ Favorites
    // is its only home.
    await db.insertArticleIfNew(Article(
      sourceId: source.id!,
      guid: 'unread favorite',
      title: 'Unread favorite',
      contentMarkdown: 'Body',
      publishedAt: DateTime(2019, 1, 1).millisecondsSinceEpoch,
      createdAt: DateTime(2019, 1, 1).millisecondsSinceEpoch,
      fetched: 1,
      read: 0,
    ));
    final unreadFavorite = (await db.getArticles())
        .firstWhere((a) => a.title == 'Unread favorite');
    await db.setFavorite(unreadFavorite.id!, true);
    // Favorite one read article too: under ★ it sorts above the unread one.
    final readFavorite = (await db.getArticles())
        .firstWhere((a) => a.title == 'Old essay read today');
    await db.setFavorite(readFavorite.id!, true);
  });

  testWidgets('Read tab orders by reading time', (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(), home: const HomeScreen()));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    final oldY = tester.getTopLeft(find.text('Old essay read today')).dy;
    final freshY = tester.getTopLeft(find.text('Fresh news read earlier')).dy;
    expect(oldY, lessThan(freshY));
    expect(find.text('2020'), findsNothing);
    expect(find.textContaining('WEDNESDAY, JANUARY 1'), findsNothing,
        reason: 'headers follow the reading date, not publication');
  });

  testWidgets('a favorited-but-unread article appears under ★ Favorites',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(), home: const HomeScreen()));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    // "All" lists only read articles: the unread favorite stays hidden.
    expect(find.text('Unread favorite'), findsNothing);

    await tester.tap(find.text('★ Favorites'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    // Both favorites show; the read one sorts before the unread one, and the
    // non-favorite read article stays out.
    expect(find.text('Old essay read today'), findsOneWidget);
    expect(find.text('Unread favorite'), findsOneWidget);
    expect(find.text('Fresh news read earlier'), findsNothing);
    final readY = tester.getTopLeft(find.text('Old essay read today')).dy;
    final unreadY = tester.getTopLeft(find.text('Unread favorite')).dy;
    expect(readY, lessThan(unreadY));

    // Unfavoriting the unread favorite removes it again.
    await tester.tap(find.descendant(
      of: find.widgetWithText(ListTile, 'Unread favorite'),
      matching: find.byTooltip('Remove from Favorites'),
    ));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('Unread favorite'), findsNothing);
    expect(find.text('Old essay read today'), findsOneWidget);
  });

  test('marking read records the time; unread clears it', () async {
    final a = (await db.getArticles()).first;
    await db.markArticleRead(a.id!, read: false);
    expect((await db.getArticle(a.id!))!.readAt, isNull);
    final before = DateTime.now().millisecondsSinceEpoch;
    await db.markArticleRead(a.id!);
    expect((await db.getArticle(a.id!))!.readAt,
        greaterThanOrEqualTo(before));
  });
}
