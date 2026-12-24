// Work started before the server was reachable (or after a failed load) must
// not replace files this tab never read.
@TestOn('chrome')
library;

import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:islami_bilgi_yarismasi_admin/data/models/game_config_models.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/main.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';

import '../helpers/fake_asset_server.dart';

const _series = 'data/series.json';
const _hadiths = 'data/hadiths.json';
const _config = 'data/game_config.json';
const _counters = 'data/id_counters.json';
const _dialog = 'Files Already on the Server';

class _FakePicker extends FilePicker {
  _FakePicker(String name, String body)
      : _result = FilePickerResult([
          PlatformFile(
            name: name,
            size: body.length,
            bytes: Uint8List.fromList(utf8.encode(body)),
          ),
        ]);
  final FilePickerResult _result;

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
  }) async =>
      _result;
}

void main() {
  late FakeAssetServer server;
  late bool up;

  setUp(() {
    server = FakeAssetServer()
      ..seed(_series,
          '[{"id":1,"name":"Old","sort_order":1,"is_locked":false,"icon_emoji":"A"}]')
      ..seed('data/books.json', '[]')
      ..seed('data/rewards.json', '[]')
      ..seed(_counters, '{"last_series_id":4}')
      ..seed(_hadiths, '[{"text":"Old 1","source":"S"}]');
    up = false;
    server.intercept =
        (_) async => up ? null : throw http.ClientException('refused');
  });

  Future<ProviderContainer> open(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        assetServerClientProvider
            .overrideWithValue(AssetServerClient(client: server.client)),
      ],
      child: const AdminApp(),
    ));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(AdminApp)),
        listen: false);
  }

  Future<void> addHadith(WidgetTester tester) async {
    await tester.tap(find.text('Hadiths').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add Hadith'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'New');
    await tester.enterText(find.byType(TextFormField).at(1), 'S');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
  }

  void addSeries(ProviderContainer tab) =>
      tab.read(contentStateProvider.notifier).addSeries(const SeriesModel(
            id: 0,
            name: 'New',
            sortOrder: 1,
            isLocked: false,
            iconEmoji: 'B',
          ));

  /// Lets the 30 s connectivity poll find the server.
  Future<void> reconnect(WidgetTester tester) async {
    up = true;
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Server Reconnected'), findsOneWidget);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  Future<void> ctrlS(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  }

  List<Object?> values(String path, String key) => [
        for (final item in jsonDecode(server.files[path]!) as List)
          (item as Map)[key],
      ];

  testWidgets('Save to Server replaces nothing until the author agrees',
      (tester) async {
    // Unreadable, so the ZIP leaves it out instead of failing on an empty one.
    server.intercept = (r) async => !up
        ? throw http.ClientException('refused')
        : r.url.path.endsWith('feedback.json')
            ? http.Response('{"error":"disk"}', 500)
            : null;
    final tab = await open(tester);
    await addHadith(tester);
    addSeries(tab);
    await reconnect(tester);
    await tap(tester, 'Save to Server');

    expect(values(_hadiths, 'text'), ['Old 1']);
    expect(values(_series, 'name'), ['Old']);
    expect(find.text(_dialog), findsOneWidget);
    expect(find.text('• $_hadiths'), findsOneWidget);
    expect(find.text('• $_series'), findsOneWidget);
    expect(find.text('• data/books.json'), findsNothing);

    await tester.tap(find.text('Export ZIP'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Export successful'), findsOneWidget);
    expect(find.text(_dialog), findsOneWidget);

    await tap(tester, 'Cancel');
    expect(server.writes.keys, everyElement(_counters));
    expect(tab.read(contentStateProvider).hadiths.single.text, 'New');
    expect(tab.read(hasUnsavedWorkProvider), isTrue);

    await ctrlS(tester);
    expect(find.text(_dialog), findsOneWidget);
    await tap(tester, 'Replace Server Files');
    expect(values(_hadiths, 'text'), ['New']);
    expect(values(_series, 'name'), ['New']);
    expect(values(_series, 'id'), [5], reason: 'ids 1 to 4 were issued before');
    expect(server.json(_counters)['last_series_id'], 5);
    expect(tab.read(hasUnsavedWorkProvider), isFalse);

    // Later edits of the replaced file save as usual.
    tab.read(contentStateProvider.notifier).deleteHadith(0);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(values(_hadiths, 'text'), isEmpty);
    await close(tester);
  });

  testWidgets('Reload from Server drops the local work and writes nothing',
      (tester) async {
    final tab = await open(tester);
    await addHadith(tester);
    await reconnect(tester);
    await tap(tester, 'Save to Server');
    await tap(tester, 'Reload from Server');

    expect(tab.read(contentStateProvider).hadiths.single.text, 'Old 1');
    expect(server.writes, isEmpty);
    expect(tab.read(hasUnsavedWorkProvider), isFalse);
    await addHadith(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(values(_hadiths, 'text'), ['Old 1', 'New']);
    await close(tester);
  });

  testWidgets('a manual save after a failed load asks first', (tester) async {
    server.seed('data/content/book_1.json', '{broken');
    up = true;
    final tab = await open(tester);
    expect(tab.read(autoLoadProvider), AutoLoadStatus.failed);
    await addHadith(tester);
    await ctrlS(tester);
    expect(find.text(_dialog), findsOneWidget);
    expect(values(_hadiths, 'text'), ['Old 1']);
    await tap(tester, 'Cancel');

    // The load fails again, so the work must survive the reload.
    await ctrlS(tester);
    await tap(tester, 'Reload from Server');
    expect(tab.read(contentStateProvider).hadiths.single.text, 'New');
    expect(values(_hadiths, 'text'), ['Old 1']);
    await close(tester);
  });

  testWidgets('an empty server gets the files without a question',
      (tester) async {
    server.files.clear();
    final tab = await open(tester);
    await addHadith(tester);
    addSeries(tab);
    await reconnect(tester);
    await tap(tester, 'Save to Server');
    expect(find.text(_dialog), findsNothing);
    expect(values(_hadiths, 'text'), ['New']);
    expect(values(_series, 'id'), [1]);
    expect(tab.read(canUndoProvider), isTrue,
        reason: 'no id changed, so the history is still valid');
    await close(tester);
  });

  testWidgets('one file that cannot be checked stops the whole save',
      (tester) async {
    server.files.remove(_series);
    final tab = await open(tester);
    await addHadith(tester);
    addSeries(tab);
    server.intercept = (r) async => !up
        ? throw http.ClientException('refused')
        : r.url.path.endsWith(_hadiths)
            ? http.Response('{"error":"disk"}', 500)
            : null;
    await reconnect(tester);
    await tap(tester, 'Save to Server');
    expect(find.textContaining('Nothing was saved'), findsOneWidget);
    expect(server.files, isNot(contains(_series)));
    await close(tester);
  });

  testWidgets('a file that changed while the dialog was open is not replaced',
      (tester) async {
    await open(tester);
    await addHadith(tester);
    await reconnect(tester);
    await tap(tester, 'Save to Server');
    server.seed(_hadiths, '[{"text":"Newer","source":"S"}]');
    await tap(tester, 'Replace Server Files');
    expect(values(_hadiths, 'text'), ['Newer']);
    await ctrlS(tester);
    expect(find.text(_dialog), findsOneWidget);
    await close(tester);
  });

  testWidgets('an unread game_config.json is part of the question',
      (tester) async {
    server.seed(_config, '{"quiz":{"lives":5}}');
    final tab = await open(tester);
    const defaults = GameConfigState.defaults;
    tab.read(gameConfigProvider.notifier).importContent(
        defaults.copyWith(quiz: defaults.quiz.copyWith(lives: 7)));
    await addHadith(tester);
    await reconnect(tester);
    await tap(tester, 'Save to Server');
    expect(find.text('• $_config'), findsOneWidget);
    expect(server.json(_config)['quiz']['lives'], 5);
    await tap(tester, 'Replace Server Files');
    expect(server.json(_config)['quiz']['lives'], 7);
    await close(tester);
  });

  testWidgets('a confirmed import replaces its own files only', (tester) async {
    final tab = await open(tester);
    addSeries(tab);
    await tester.pumpAndSettle();
    FilePicker.platform =
        _FakePicker('hadiths.json', '[{"text":"Imported","source":"S"}]');
    await tester.tap(find.widgetWithText(FilledButton, 'Import').first);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Import')));
    await tester.pumpAndSettle();
    await reconnect(tester);
    await tap(tester, 'Save to Server');
    expect(find.text('• $_series'), findsOneWidget);
    expect(find.text('• $_hadiths'), findsNothing);
    await tap(tester, 'Replace Server Files');
    expect(values(_hadiths, 'text'), ['Imported']);
    await close(tester);
  });

  testWidgets('an open form draft stops a save that may change ids',
      (tester) async {
    final tab = await open(tester);
    addSeries(tab);
    tab.read(formDraftDirtyProvider.notifier).state = true;
    await reconnect(tester);
    await tap(tester, 'Save to Server');
    expect(find.textContaining('save or discard the open Explorer form'),
        findsOneWidget);
    expect(server.writes, isEmpty);
    expect(tab.read(contentStateProvider).series.single.id, 1);
    await close(tester);
  });

  Future<void> undoOrRedo(WidgetTester tester, {bool redo = false}) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (redo) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    if (redo) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  for (final redo in [false, true]) {
    testWidgets(
        'an id the server used does not return through '
        '${redo ? 'redo' : 'undo'} after the save', (tester) async {
      up = true;
      final tab = await open(tester);
      expect(tab.read(autoLoadProvider), AutoLoadStatus.loaded);
      up = false;
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();

      final content = tab.read(contentStateProvider.notifier);
      void remember() => tab
          .read(historyProvider.notifier)
          .pushState(tab.read(contentStateProvider));
      List<int> ids() =>
          [for (final s in tab.read(contentStateProvider).series) s.id];
      remember();
      addSeries(tab);
      expect(ids(), [1, 5]);
      if (redo) {
        await undoOrRedo(tester);
        expect(tab.read(canRedoProvider), isTrue);
      } else {
        remember();
        content.deleteSeries(5);
      }
      expect(ids(), [1]);

      // Meanwhile another tab issued id 5.
      server.seed(_counters, '{"last_series_id":5}');
      await reconnect(tester);
      await tap(tester, 'Save to Server');
      await undoOrRedo(tester, redo: redo);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(ids(), [1]);
      expect(values(_series, 'id'), [1]);
      await close(tester);
    });
  }

  testWidgets('an import into a tab whose load failed asks first',
      (tester) async {
    server.seed('data/content/book_1.json', '{broken');
    up = true;
    final tab = await open(tester);
    expect(tab.read(autoLoadProvider), AutoLoadStatus.failed);
    FilePicker.platform =
        _FakePicker('hadiths.json', '[{"text":"Imported","source":"S"}]');
    Future<void> import(String answer) async {
      final button = find.widgetWithText(FilledButton, 'Import').first;
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Replace Server Files?'), findsOneWidget);
      expect(find.textContaining(_hadiths), findsOneWidget);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text(answer)));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }

    await import('Cancel');
    expect(tab.read(contentStateProvider).hadiths, isEmpty);
    expect(server.writes, isEmpty);
    await import('Import');
    expect(values(_hadiths, 'text'), ['Imported']);
    await close(tester);
  });

  testWidgets('a second Ctrl+S during the check does not blame the content',
      (tester) async {
    final tab = await open(tester);
    await addHadith(tester);
    await reconnect(tester);
    await tap(tester, 'Dismiss');
    final release = Completer<void>();
    server.intercept = (r) async {
      if (r.url.path.endsWith(_hadiths)) await release.future;
      return null;
    };
    await ctrlS(tester);
    await ctrlS(tester);
    expect(find.textContaining('content errors'), findsNothing);
    expect(find.textContaining('still running'), findsOneWidget);
    release.complete();
    await tester.pumpAndSettle();
    expect(find.text(_dialog), findsOneWidget);
    expect(tab.read(hasUnsavedWorkProvider), isTrue);
    await close(tester);
  });

  testWidgets('a failed check still reports the new ids', (tester) async {
    final tab = await open(tester);
    await addHadith(tester);
    addSeries(tab);
    server.intercept = (r) async => !up
        ? throw http.ClientException('refused')
        : r.url.path.endsWith(_hadiths)
            ? http.Response('{"error":"disk"}', 500)
            : null;
    await reconnect(tester);
    await tap(tester, 'Save to Server');
    expect(find.textContaining('could not be checked'), findsOneWidget);
    expect(find.textContaining('1 new item got a new id'), findsOneWidget);
    expect(find.textContaining('Undo history cleared'), findsOneWidget);
    await close(tester);
  });
}
