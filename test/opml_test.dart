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
    // `>` need not be escaped in XML text; XmlBuilder leaves it literal.
    expect(xml, contains('text="Top &lt;Feed>"'));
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
