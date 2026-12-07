// The live parts of the old end-to-end wireframe, after the public profile,
// Shared tab and email inbox were removed:
//   - swipe-right on any unread feed row marks it read (and the row stays)
//   - opening Home never flashes the add-a-source screen
//   - the share/note overlay: Twitter is the only checkbox channel, inert
//     until connected, while copy link and email stay immediate hand-offs
//   - Share closes instantly while publishing continues in the background
//   - a note about several highlights together leads the shared text
//   - the share channel starts as it was last time
import 'dart:async';
import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/models.dart';
import 'package:einkreader/screens/home_screen.dart';
import 'package:einkreader/services/archive_store.dart';
import 'package:einkreader/services/sync_service.dart';
import 'package:einkreader/services/tweet_card.dart';
import 'package:einkreader/services/twitter_service.dart';
import 'package:einkreader/theme.dart';
import 'package:einkreader/widgets/article_feed.dart';
import 'package:einkreader/widgets/share_note_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Stands in for the connected X account without any network.
class _FakeTwitter extends TwitterService {
  _FakeTwitter({this.connected = false, this.gate});

  final bool connected;
  final Future<void>? gate;
  final posts = <String>[];

  @override
  Future<bool> get isConnected async => connected;

  @override
  Future<void> postTweet(String text,
      {String? quoteTweetId, QuotedTweet? quoted}) async {
    await gate;
    posts.add(text);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = AppDatabase.instance;
  late Article article;
  late Highlight highlight;
  late TwitterService originalTwitter;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    SyncService.instance.autoSyncOnLaunch = false;
    originalTwitter = SyncService.instance.twitter;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final tmp = Directory.systemTemp.createTempSync('einkreader_pipeline');
    db.debugDatabasePath = p.join(tmp.path, 'test.db');
    ArchiveStore.instance.debugConfigure(basePath: p.join(tmp.path, 'a'));

    final source = await db.insertSource(Source(
        type: SourceType.rss,
        title: 'Feed',
        url: 'https://x',
        createdAt: 0,
        lifespanSecs: 0));
    await db.insertArticleIfNew(Article(
      sourceId: source.id!,
      guid: 'a1',
      title: 'Unread Story',
      contentMarkdown: 'the passage lives here',
      publishedAt: 100,
      createdAt: 100,
      fetched: 1,
    ));
    // A plain unread article that stays in the river — the one above carries a
    // highlight, which the river leaves out.
    await db.insertArticleIfNew(Article(
      sourceId: source.id!,
      guid: 'a2',
      title: 'Plain Story',
      contentMarkdown: 'body',
      publishedAt: 100,
      createdAt: 100,
      fetched: 1,
    ));
    article =
        (await db.getArticles()).firstWhere((a) => a.title == 'Unread Story');
    await db.insertHighlight(Highlight(
        articleId: article.id!,
        text: 'the passage lives here',
        createdAt: 1));
    highlight = (await db.getHighlights()).single;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SyncService.instance.twitter = _FakeTwitter();
  });

  tearDown(() {
    SyncService.instance.twitter = originalTwitter;
  });

  Future<void> settle(WidgetTester tester) async {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  Future<void> setLastTwitter(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('share_last_twitter', value);
  }

  final field = find.widgetWithText(TextField, 'Your note (optional)');

  Widget shareDialog({List<Highlight>? highlights, Key? key}) => MaterialApp(
    theme: buildEinkTheme(),
    home: Scaffold(
      body: ShareNoteDialog(
        key: key,
        article: article,
        highlights: highlights ?? [highlight],
        shareByDefault: true,
      ),
    ),
  );

  testWidgets('swiping an unread feed row right marks it read in place',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildEinkTheme(),
      home: Scaffold(
        body: ArticleFeed(
          articles: [article],
          emptyMessage: 'empty',
          onChanged: () {},
        ),
      ),
    ));
    await settle(tester);

    expect(article.read, 0);
    await tester.drag(find.text('Unread Story'), const Offset(400, 0));
    await settle(tester);

    final updated = (await tester.runAsync(() => db.getArticle(article.id!)))!;
    expect(updated.read, 1, reason: 'swipe right = mark as read, everywhere');
    // The row is not dismissed — still on screen.
    expect(find.text('Unread Story'), findsOneWidget);
    // Restore unread for later assertions.
    await tester
        .runAsync(() => db.markArticleRead(article.id!, read: false));
  });

  testWidgets('composer: Twitter is inert until connected; hand-offs active',
      (tester) async {
    await tester.pumpWidget(shareDialog());
    await settle(tester);
    await settle(tester);

    expect(find.text('Compose an email…'), findsOneWidget);
    expect(find.text('Copy article link'), findsOneWidget);
    expect(find.text('Tweet it'), findsOneWidget);
    expect(find.text('connect Twitter in Settings'), findsOneWidget);
    // Twitter is the only checkbox channel, and it starts blank.
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    expect(find.byIcon(Icons.check_box_outlined), findsNothing);

    // Tapping the inert row changes nothing.
    await tester.ensureVisible(find.text('Tweet it'));
    await tester.tap(find.text('Tweet it'), warnIfMissed: false);
    await settle(tester);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
  });

  testWidgets('Share closes the dialog instantly even when publishing hangs',
      (tester) async {
    // A connected account whose post never answers: the dialog must still
    // close immediately, with the share continuing in the background.
    final gate = Completer<void>();
    SyncService.instance.twitter = _FakeTwitter(connected: true, gate: gate.future);
    await setLastTwitter(true);

    await tester.pumpWidget(MaterialApp(
      theme: buildEinkTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: OutlinedButton(
              onPressed: () => ShareNoteDialog.open(
                context,
                article: article,
                highlight: highlight,
                shareByDefault: true,
              ),
              child: const Text('open composer'),
            ),
          ),
        ),
      ),
    ));
    await settle(tester);
    await tester.tap(find.text('open composer'));
    await settle(tester);
    await settle(tester);
    expect(field, findsOneWidget);

    await tester.ensureVisible(find.text('Share'));
    await tester.tap(find.text('Share'), warnIfMissed: false);
    // Let the local note write land (the publish stays hung), then pump
    // just past the route transition — not pumpAndSettle, which would also
    // fast-forward the snackbar away.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(field, findsNothing,
        reason: 'the dialog is gone before the network answers');
    expect(find.text('Sharing…'), findsOneWidget,
        reason: 'a snackbar reports the background share');

    // Let the hung publish finish so nothing leaks into later tests.
    gate.complete();
    await settle(tester);
  });

  testWidgets('a note about several highlights leads the shared text',
      (tester) async {
    final second = (await tester.runAsync(() async {
      await db.insertHighlight(Highlight(
          articleId: article.id!, text: 'a second passage', createdAt: 2));
      return (await db.getHighlights())
          .firstWhere((h) => h.text == 'a second passage');
    }))!;
    final twitter = _FakeTwitter(connected: true);
    SyncService.instance.twitter = twitter;
    await setLastTwitter(true);

    await tester.pumpWidget(
        shareDialog(highlights: [highlight, second], key: const ValueKey('multi')));
    await settle(tester);
    await settle(tester);

    expect(find.textContaining('2 highlights ·'), findsOneWidget);
    expect(find.text('Shared with these highlights'), findsOneWidget);
    await tester.enterText(field, 'both say the same thing');
    await settle(tester);
    await tester.ensureVisible(find.text('Share'));
    await tester.tap(find.text('Share'), warnIfMissed: false);
    for (var i = 0; i < 4; i++) {
      await settle(tester);
    }

    final shared = twitter.posts.single;
    expect(shared, contains('both say the same thing'));
    expect(shared, contains('the passage lives here'));
    expect(shared, contains('a second passage'));
    await tester.runAsync(() => db.deleteHighlight(second.id!));
  });

  testWidgets('the share channel starts as it was last time', (tester) async {
    SyncService.instance.twitter = _FakeTwitter(connected: true);

    await setLastTwitter(false);
    await tester.pumpWidget(shareDialog(key: const ValueKey('off')));
    await settle(tester);
    await settle(tester);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget,
        reason: 'unchecked last time, unchecked now');
    expect(find.byIcon(Icons.check_box_outlined), findsNothing);

    await setLastTwitter(true);
    // A distinct key forces a fresh widget state with the new preference.
    await tester.pumpWidget(shareDialog(key: const ValueKey('on')));
    await settle(tester);
    await settle(tester);
    expect(find.byIcon(Icons.check_box_outlined), findsOneWidget,
        reason: 'checked last time, checked now');
    expect(find.byIcon(Icons.check_box_outline_blank), findsNothing);
  });

  testWidgets('an unchecked Tweet is remembered for the next share',
      (tester) async {
    SyncService.instance.twitter = _FakeTwitter(connected: true);
    await setLastTwitter(true);

    await tester.pumpWidget(shareDialog());
    await settle(tester);
    await settle(tester);
    expect(find.byIcon(Icons.check_box_outlined), findsOneWidget);

    await tester.tap(find.text('Tweet it'));
    await settle(tester);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);

    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await settle(tester);
    final prefs = (await tester.runAsync(
        () => SharedPreferences.getInstance()))!;
    expect(prefs.getBool('share_last_twitter'), isFalse,
        reason: 'the unchecked channel is the new default');
  });

  testWidgets('opening the app never flashes the add-a-source screen',
      (tester) async {
    // Sources exist in the db; before the first load lands the feed must
    // render blank, not the empty-state call-to-action.
    await tester.pumpWidget(
        MaterialApp(theme: buildEinkTheme(), home: const HomeScreen()));
    await tester.pump(); // first frame, load still in flight
    expect(find.textContaining('No sources yet'), findsNothing);
    await settle(tester);
    await settle(tester);
    expect(find.text('Plain Story'), findsOneWidget,
        reason: 'the feed appears directly');
  });
}
