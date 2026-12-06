import 'dart:async';

import 'package:flutter/material.dart';

import 'db/app_database.dart';
import 'screens/home_screen.dart';
import 'services/archive_store.dart';
import 'services/legacy_cleanup.dart';
import 'services/reading_settings.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Resolve the offline archive directory up front so stored images render on
  // a cold start, before any sync runs.
  await ArchiveStore.instance.ensureInitialized();
  // Before the first frame, so an article never renders with defaults first.
  await ReadingSettings.instance.load();
  // Drops preferences that belonged to features removed in a past release.
  await LegacyCleanup.run();
  runApp(const EinkReaderApp());
  // Builds (or tops up) the search index in the background.
  unawaited(AppDatabase.instance.buildSearchIndex());
}

class EinkReaderApp extends StatelessWidget {
  const EinkReaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'eink reader',
      debugShowCheckedModeBanner: false,
      theme: buildEinkTheme(),
      home: const HomeScreen(),
    );
  }
}
