// DashboardScreen reaches dart:js_interop through the ZIP download helper, so
// this runs with `flutter test --platform chrome`.
@TestOn('chrome')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/id_counters.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/id_counters_sync_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/dashboard/dashboard_screen.dart';

import '../../helpers/fake_asset_server.dart';
import '../../helpers/file_versions.dart';

// Re-review item 5: ids given to id-less questions by an import while
// connected must be reserved on the server, so a second tab that reserves
// afterwards gets ids above them.

class _FakePicker extends FilePicker {
  _FakePicker(this.result);
  final FilePickerResult? result;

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
      result;
}

const _countersPath = 'data/id_counters.json';

const _current = ContentState(
  series: [
    SeriesModel(
      id: 1,
      name: 'Seri',
      sortOrder: 1,
      isLocked: false,
      iconEmoji: 'A',
    ),
  ],
  books: [
    BookModel(
      id: 1,
      title: 'Kitap',
      description: 'Açıklama',
      assetImage: 'assets/images/book_1/cover.webp',
      bookOrder: 1,
      seriesId: 1,
      contentFile: 'book_1.json',
    ),
  ],
  contentFiles: {'book_1.json': []},
  rewards: [],
  hadiths: [],
);

String _idLessQuestion(String text) => jsonEncode({
      'question_text': text,
      'option_a': 'a',
      'option_b': 'b',
      'option_c': 'c',
      'option_d': 'd',
      'correct_option': 'A',
      'explanation': 'e',
      'type': 'multiple_choice',
    });

void main() {
  testWidgets('import numbers id-less questions above the server counter and '
      'reserves them', (tester) async {
    final server = FakeAssetServer()
      ..seed(_countersPath, jsonEncode(_current.idCounters.toJson()));
    final levels = '{"levels":[{"id":1,"book_id":1,"category_name":"c",'
        '"level_order":1,"title":"L","questions":['
        '${_idLessQuestion('q1')},${_idLessQuestion('q2')},'
        '${_idLessQuestion('q3')}]}]}';
    FilePicker.platform = _FakePicker(FilePickerResult([
      PlatformFile(
        name: 'book_1.json',
        size: levels.length,
        bytes: Uint8List.fromList(utf8.encode(levels)),
      ),
    ]));

    await tester.pumpWidget(ProviderScope(
      overrides: [
        replaceableFiles,
        assetServerClientProvider
            .overrideWithValue(AssetServerClient(client: server.client)),
        isServerConnectedProvider.overrideWithValue(true),
        contentStateProvider.overrideWith((ref) => ContentNotifier(_current)),
      ],
      child: const MaterialApp(home: DashboardScreen()),
    ));
    await tester.pumpAndSettle();
    final container =
        ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    final loaded = container.read(contentStateProvider);
    container.read(savedBaselineProvider.notifier).state = loaded;

    // Simulate another tab advancing the counter after the dashboard's
    // initial sync, so the import must reserve against a newer server file.
    server.seed(
      _countersPath,
      jsonEncode({
        'last_series_id': 1,
        'last_book_id': 1,
        'last_level_id': 1,
        'last_question_id': 100,
      }),
    );
    expect(container.read(contentStateProvider).idCounters.question,
        lessThan(100));

    await tester.tap(find.widgetWithText(FilledButton, 'Import').first);
    await tester.pumpAndSettle();

    final ids = [
      for (final level in container
          .read(contentStateProvider)
          .contentFiles['book_1.json']!)
        for (final q in level.questions) q.id!,
    ];
    expect(ids, hasLength(3));
    expect(ids.reduce((a, b) => a < b ? a : b), greaterThan(100),
        reason: 'ids were numbered from the local counters, not reserved '
            'above the server counter');
    final top = ids.reduce((a, b) => a > b ? a : b);
    expect(server.json(_countersPath)['last_question_id'],
        greaterThanOrEqualTo(top),
        reason: 'the imported ids were never recorded on the server');

    // A second tab reserving afterwards must land above them.
    final other = ProviderContainer(overrides: [
      assetServerClientProvider
          .overrideWithValue(AssetServerClient(client: server.client)),
      isServerConnectedProvider.overrideWithValue(true),
    ]);
    addTearDown(other.dispose);
    final next = await tester.runAsync(() => other
        .read(serverIdCountersSyncProvider)
        .reserveIds(IdKind.question));
    expect(next, greaterThan(top));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
