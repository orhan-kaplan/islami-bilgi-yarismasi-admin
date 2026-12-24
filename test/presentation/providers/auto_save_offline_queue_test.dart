import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

import '../../helpers/file_versions.dart';

ContentState _validState() {
  return const ContentState(
    series: [
      SeriesModel(
        id: 1,
        name: 'Series',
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
    },
    rewards: [],
    hadiths: [],
  );
}

/// Connectivity that the test flips by hand, so a session can start offline
/// and reconnect later.
class _ManualConnectivity extends StateNotifier<ServerConnectivity>
    implements ServerConnectivityNotifier {
  _ManualConnectivity() : super(ServerConnectivity.disconnected);

  void connect() => state = ServerConnectivity.connected;
}

class _AlreadyLoadedAutoLoad extends StateNotifier<AutoLoadStatus>
    implements AutoLoadNotifier {
  _AlreadyLoadedAutoLoad() : super(AutoLoadStatus.loaded);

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

void main() {
  group('AutoSaveController offline queue', () {
    late List<http.Request> capturedRequests;
    late _ManualConnectivity connectivity;

    ProviderContainer createContainer({required http.Client mockClient}) {
      connectivity = _ManualConnectivity();
      final initial = _validState();
      final container = ProviderContainer(
        overrides: [
          replaceableFiles,
          assetServerClientProvider.overrideWithValue(
            AssetServerClient(
              baseUrl: 'http://localhost:8080',
              client: mockClient,
            ),
          ),
          serverConnectivityProvider.overrideWith((ref) => connectivity),
          autoLoadProvider.overrideWith((ref) => _AlreadyLoadedAutoLoad()),
        ],
      );
      addTearDown(container.dispose);

      container.read(contentStateProvider.notifier).importContent(initial);
      container.read(savedBaselineProvider.notifier).state = initial;
      return container;
    }

    setUp(() {
      capturedRequests = [];
    });

    List<http.Request> putsFor(String path) => capturedRequests
        .where((r) => r.method == 'PUT' && r.url.path.endsWith(path))
        .toList();

    test('edits made while disconnected are saved after reconnecting',
        () async {
      final mockClient = MockClient((request) async {
        capturedRequests.add(request);
        // No id_counters.json on the server yet: the counters write reads it
        // first, and a 200 with an empty body is malformed.
        if (request.method == 'GET') {
          return http.Response('{"error":"Not found"}', 404);
        }
        return http.Response('', 200);
      });
      final container = createContainer(mockClient: mockClient);
      container.read(autoSaveControllerProvider);

      // Sunucu kapalıyken düzenle.
      container.read(contentStateProvider.notifier).updateSeries(
            container
                .read(contentStateProvider)
                .series
                .first
                .copyWith(name: 'Offline Edit'),
          );

      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(putsFor('data/series.json'), isEmpty);

      // Yeniden bağlan ve flush et (reconnection dialog / Ctrl+S yolu).
      connectivity.connect();
      await container.read(autoSaveControllerProvider.notifier).flushPendingSaves();

      expect(putsFor('data/series.json'), isNotEmpty);
      expect(
        putsFor('data/series.json').last.body,
        contains('Offline Edit'),
      );
      expect(container.read(isDirtyProvider), isFalse);
    });

    test('a flush attempted while disconnected does not drop pending files',
        () async {
      final mockClient = MockClient((request) async {
        capturedRequests.add(request);
        return http.Response('', 200);
      });
      final container = createContainer(mockClient: mockClient);
      container.read(autoSaveControllerProvider);

      container.read(contentStateProvider.notifier).updateSeries(
            container
                .read(contentStateProvider)
                .series
                .first
                .copyWith(name: 'Offline Edit'),
          );
      await Future<void>.delayed(const Duration(milliseconds: 2500));

      // Kullanıcı bağlantı yokken Ctrl+S'e basar.
      await container.read(autoSaveControllerProvider.notifier).flushPendingSaves();
      expect(putsFor('data/series.json'), isEmpty);

      // Sonra bağlantı gelir; değişiklik hâlâ kuyrukta olmalı.
      connectivity.connect();
      await container.read(autoSaveControllerProvider.notifier).flushPendingSaves();

      expect(putsFor('data/series.json'), isNotEmpty);
    });
  });
}
