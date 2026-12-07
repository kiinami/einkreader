import 'dart:async';
import 'dart:io';

import 'package:einkreader/db/app_database.dart';
import 'package:einkreader/screens/settings_screen.dart';
import 'package:einkreader/services/archive_store.dart';
import 'package:einkreader/theme.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A file picker whose result the test releases, so the import can be observed
/// while the picker is still open.
class _PendingFilePicker extends FilePicker {
  final completer = Completer<FilePickerResult?>();

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) =>
      completer.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    AppDatabase.instance.debugDatabasePath = p.join(
        Directory.systemTemp.createTempSync('einkreader_opml_set').path,
        'test.db');
    ArchiveStore.instance.debugConfigure(
        basePath:
            Directory.systemTemp.createTempSync('einkreader_opml_arch').path);
  });

  testWidgets('Backup offers OPML subscription import and export',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(),
        home: const SettingsScreen(section: SettingsSection.backup)));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.text('Subscriptions (OPML)'), findsOneWidget);
    expect(find.text('Export subscriptions'), findsOneWidget);
    expect(find.text('Import subscriptions'), findsOneWidget);
  });

  testWidgets('Import disables backups while the picker is open and survives '
      'disposal', (tester) async {
    final fake = _PendingFilePicker();
    FilePicker.platform = fake;

    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
        theme: buildEinkTheme(),
        home: const SettingsScreen(section: SettingsSection.backup)));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Import subscriptions'));
    await tester.pump();

    OutlinedButton button(String label) => tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, label));
    expect(button('Back up now').onPressed, isNull,
        reason: 'a backup must not snapshot a partial import');
    expect(button('Restore from backup').onPressed, isNull,
        reason: 'a restore must not swap the database under the importer');

    // The user leaves the screen while the system picker is still open; the
    // screen must not call setState after dispose when the picker returns.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    fake.completer.complete(FilePickerResult([
      PlatformFile(
          path: p.join(Directory.systemTemp.path, 'gone.opml'),
          name: 'gone.opml',
          size: 0),
    ]));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
