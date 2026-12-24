import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';

import '../../helpers/fake_asset_server.dart';
import '../../helpers/file_versions.dart';

// Review follow-up 4 (A16) and nit 5a.

class _LoadedAutoLoad extends StateNotifier<AutoLoadStatus>
    implements AutoLoadNotifier {
  _LoadedAutoLoad() : super(AutoLoadStatus.loaded);

  @override
  bool get hasLoadedOnce => true;

  @override
  bool get loadedFromServer => true;

  @override
  Future<void> performAutoLoad({bool force = false}) async {}

  @override
  void markSessionLoaded() {}

  @override
  void markSyncedToServer() {}
}

ContentState _state() => const ContentState(
      series: [
        SeriesModel(
          id: 1,
          name: 'S',
          sortOrder: 1,
          isLocked: false,
          iconEmoji: 'A',
        ),
      ],
      books: [
        BookModel(
          id: 1,
          title: 'Book 1',
          description: 'Desc',
          assetImage: 'assets/images/book_1.png',
          bookOrder: 1,
          seriesId: 1,
          contentFile: 'book_1.json',
        ),
        BookModel(
          id: 2,
          title: 'Book 2',
          description: 'Desc',
          assetImage: 'assets/images/book_2.png',
          bookOrder: 2,
          seriesId: 1,
          contentFile: 'book_2.json',
        ),
      ],
      contentFiles: {
        'book_1.json': [
          LevelModel(
            id: 1,
            bookId: 1,
            categoryName: 'Cat',
            levelOrder: 1,
            title: 'Level',
            unlockScore: 0,
            questions: [],
          ),
        ],
        'book_2.json': [],
      },
      rewards: [],
      hadiths: [],
    );

void main() {
  late FakeAssetServer server;
  late ProviderContainer container;

  setUp(() {
    server = FakeAssetServer()
      ..seed('data/books.json', '[]')
      ..seed('data/content/book_2.json', '{"levels":[]}');
    container = ProviderContainer(overrides: [
      replaceableFiles,
      assetServerClientProvider
          .overrideWithValue(AssetServerClient(client: server.client)),
      isServerConnectedProvider.overrideWithValue(true),
      autoLoadProvider.overrideWith((ref) => _LoadedAutoLoad()),
    ]);
    addTearDown(container.dispose);
    container.read(contentStateProvider.notifier).importContent(_state());
    container.read(savedBaselineProvider.notifier).state =
        container.read(contentStateProvider);
    container.read(autoSaveControllerProvider);
  });

  AutoSaveController controller() =>
      container.read(autoSaveControllerProvider.notifier);

  test('A16: a removed content file survives a failed books.json write',
      () async {
    server.intercept = (r) async {
      if (r.method == 'PUT' && r.url.path == '/api/files/data/books.json') {
        return http.Response('{"error":"disk full"}', 500);
      }
      return null;
    };
    expect(container.read(contentStateProvider.notifier).deleteBook(2), isTrue);

    final ok = await controller().flushPendingSaves();

    expect(ok, isFalse);
    expect(server.files, contains('data/content/book_2.json'),
        reason: 'books.json on the server still lists book_2.json; deleting '
            'it before books.json is written leaves a dangling reference');
  });

  test('A16: once books.json is written the removed file is deleted',
      () async {
    container.read(contentStateProvider.notifier).deleteBook(2);

    final ok = await controller().flushPendingSaves();

    expect(ok, isTrue);
    expect(server.writes['data/books.json'], isNotEmpty);
    expect(server.files, isNot(contains('data/content/book_2.json')));
  });

  test('5a: a second flush does not report success while the first '
      'flush\'s DELETE is in flight and later fails', () async {
    final gate = Completer<void>();
    server.intercept = (r) async {
      if (r.method == 'DELETE' &&
          r.url.path == '/api/files/data/content/book_2.json') {
        await gate.future;
        return http.Response('{"error":"boom"}', 500);
      }
      return null;
    };
    container.read(contentStateProvider.notifier).deleteBook(2);

    final first = controller().flushPendingSaves();
    await pumpEventQueue();
    final second = controller().flushPendingSaves();
    await pumpEventQueue();

    gate.complete();
    final results = await Future.wait([first, second]);

    expect(results[0], isFalse, reason: 'the DELETE failed');
    expect(results[1], isFalse,
        reason: 'the second flush returned while that DELETE was still '
            'running; it must report its outcome');
  });
}
