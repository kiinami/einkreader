import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../db/app_database.dart';
import '../models.dart';

/// Exports RSS subscriptions as OPML 2.0 and imports OPML files back into
/// sources and folders. OPML cannot describe Twitter, Nostr or Saved Links
/// sources, so only [SourceType.rss] sources take part.
class OpmlService {
  static const fileName = 'einkreader-subscriptions.opml';

  final AppDatabase _db;

  OpmlService({AppDatabase? database}) : _db = database ?? AppDatabase.instance;

  /// Writes the current RSS subscriptions to [fileName] in [outputDir]
  /// (defaults to the temp directory), or returns null when there is nothing
  /// to export.
  Future<File?> createExport({Directory? outputDir}) async {
    final sources = await _db.getSources();
    final folders = await _db.getFolders();
    if (!sources.any((s) => s.type == SourceType.rss)) return null;
    final dir = outputDir ?? await getTemporaryDirectory();
    final file = File(p.join(dir.path, fileName));
    await file.writeAsString(buildOpml(sources, folders), flush: true);
    return file;
  }

  /// Builds an OPML 2.0 document with folders as nested outlines and feeds
  /// that are not in a folder directly under `<body>`. [XmlBuilder] escapes
  /// titles and URLs.
  static String buildOpml(List<Source> sources, List<Folder> folders) {
    final rss = sources.where((s) => s.type == SourceType.rss).toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final orderedFolders = [...folders]
      ..sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final folderIds = {for (final folder in orderedFolders) folder.id};

    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element('opml', attributes: {'version': '2.0'}, nest: () {
      builder.element('head', nest: () {
        builder.element('title', nest: 'einkreader subscriptions');
      });
      builder.element('body', nest: () {
        for (final folder in orderedFolders) {
          final members = rss.where((s) => s.folderId == folder.id).toList();
          if (members.isEmpty) continue;
          builder.element('outline', attributes: {
            'text': folder.title,
            'title': folder.title,
          }, nest: () {
            for (final source in members) {
              _feedOutline(builder, source);
            }
          });
        }
        for (final source in rss) {
          if (source.folderId == null || !folderIds.contains(source.folderId)) {
            _feedOutline(builder, source);
          }
        }
      });
    });
    return builder.buildDocument().toXmlString(pretty: true, indent: '  ');
  }

  static void _feedOutline(XmlBuilder builder, Source source) {
    builder.element('outline', attributes: {
      'type': 'rss',
      'text': source.title,
      'title': source.title,
      'xmlUrl': source.url,
    });
  }
}
