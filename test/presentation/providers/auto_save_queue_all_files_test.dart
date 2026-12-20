import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';

// A8: a ZIP imported while connected queues every file. The queue used to
// sit idle until the next edit or Ctrl+S, and with no baseline the "unsaved"
// indicator never cleared even after the files were written.

class _LoadedAutoLoad extends StateNotifier<AutoLoadStatus>
    implements AutoLoadNotifier {
  _LoadedAutoLoad() : super(AutoLoadStatus.loaded);

  @override
  bool get hasLoadedOnce => true;

  @override
  bool get loadedFromServer => false;

  @override
  Future<void> performAutoLoad({bool force = false}) async {}

  @override
  void markSessionLoaded() {}

  @override
  void markSyncedToServer() {}
}

void main() {
  const imported = ContentState(
    series: [
      SeriesModel(
        id: 1,
        name: 'Imported',
        sortOrder: 1,
        isLocked: false,
        iconEmoji: 'A',
      ),
    ],
    books: [
      BookModel(
        id: 1,
        title: 'Book',
        description: 'Desc',
        assetImage: 'assets/images/book.png',
        bookOrder: 1,
        seriesId: 1,
        contentFile: 'book_1.json',
      ),
    ],
    contentFiles: {'book_1.json': []},
    rewards: [],
    hadiths: [],
  );

  final counterWrites = <http.Request>[];

  ProviderContainer makeContainer(List<String> puts) {
    counterWrites.clear();
    final container = ProviderContainer(overrides: [
      assetServerClientProvider.overrideWithValue(AssetServerClient(
        client: MockClient((r) async {
          if (r.url.path == '/api/files/data/id_counters.json') {
            if (r.method == 'GET') {
              return http.Response('{}', 200, headers: {'etag': '"v1"'});
            }
            counterWrites.add(r);
          }
          if (r.method == 'PUT') puts.add(r.url.path);
          return http.Response('{"success":true}', 200);
        }),
      )),
      isServerConnectedProvider.overrideWithValue(true),
      autoLoadProvider.overrideWith((ref) => _LoadedAutoLoad()),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  Future<void> settle(WidgetTester tester) async {
    // Well past the debounce window, with no further user action.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('queueAllFiles schedules the queued files without another edit',
      (tester) async {
    final puts = <String>[];
    final container = makeContainer(puts);
    container.read(contentStateProvider.notifier).importContent(imported);
    container.read(savedBaselineProvider.notifier).state =
        container.read(contentStateProvider);
    container.read(autoSaveControllerProvider);

    // Re-importing content identical to the loaded tree produces no change
    // event; the queue is the only thing that knows files are pending.
    container.read(autoSaveControllerProvider.notifier).queueAllFiles();
    await settle(tester);

    expect(puts, contains('/api/files/data/series.json'),
        reason: 'queued files must be scheduled, not just remembered');
    expect(puts, contains('/api/files/data/books.json'));

    container.dispose();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'an import with no prior baseline ends up clean once it is written',
      (tester) async {
    final puts = <String>[];
    final container = makeContainer(puts);
    expect(container.read(savedBaselineProvider), isNull);
    container.read(autoSaveControllerProvider);
    container.read(contentStateProvider.notifier).importContent(imported);
    container.read(autoSaveControllerProvider.notifier).queueAllFiles();
    await settle(tester);

    expect(puts, contains('/api/files/data/series.json'));
    expect(puts, contains('/api/files/data/id_counters.json'));
    expect(counterWrites.single.headers['if-match'], '"v1"');
    expect(container.read(savedBaselineProvider), isNotNull,
        reason: 'a baseline must exist once the import has been written');
    expect(container.read(hasUnsavedWorkProvider), isFalse,
        reason: 'everything is on the server, nothing may still read unsaved');

    container.dispose();
    await tester.pump(const Duration(seconds: 3));
  });
}
