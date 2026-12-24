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
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/save_failure_providers.dart';

import '../../helpers/file_versions.dart';

// A15: the reason of a failed write is kept per path, and a write the server
// refused permanently (403/409/415) is not retried as a side effect of
// editing a different file — only by a new edit of that file or a manual save.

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

const _state = ContentState(
  series: [
    SeriesModel(id: 1, name: 'S', sortOrder: 1, isLocked: false, iconEmoji: 'x'),
  ],
  books: [
    BookModel(
      id: 1,
      title: 'B',
      description: 'd',
      assetImage: 'assets/images/book_1.png',
      bookOrder: 1,
      seriesId: 1,
      contentFile: 'book_1.json',
    ),
  ],
  contentFiles: {'book_1.json': []},
  rewards: [],
  hadiths: [],
);

void main() {
  late List<String> seriesPuts;
  late int seriesStatus;

  ProviderContainer make() {
    seriesPuts = [];
    seriesStatus = 403;
    final c = ProviderContainer(overrides: [
      replaceableFiles,
      assetServerClientProvider.overrideWithValue(AssetServerClient(
        client: MockClient((r) async {
          if (r.method == 'PUT' && r.url.path.endsWith('data/series.json')) {
            seriesPuts.add(r.body);
            if (seriesStatus != 200) {
              return http.Response('{"error":"Target is read-only"}', seriesStatus);
            }
          }
          return http.Response('{"success":true}', 200);
        }),
      )),
      isServerConnectedProvider.overrideWithValue(true),
      autoLoadProvider.overrideWith((ref) => _LoadedAutoLoad()),
    ]);
    addTearDown(c.dispose);
    c.read(contentStateProvider.notifier).importContent(_state);
    c.read(savedBaselineProvider.notifier).state = c.read(contentStateProvider);
    c.read(autoSaveControllerProvider);
    return c;
  }

  testWidgets('a 403 is recorded and not retried by an unrelated edit',
      (tester) async {
    final c = make();
    final notifier = c.read(contentStateProvider.notifier);
    notifier.updateSeries(_state.series.first.copyWith(name: 'renamed'));
    await tester.pump(const Duration(seconds: 3));

    expect(seriesPuts, hasLength(1));
    expect(c.read(saveFailuresProvider)['data/series.json'],
        const SaveFailure(statusCode: 403, message: 'Target is read-only'));

    // Editing books.json re-runs validation; series.json must stay put.
    notifier.updateBook(_state.books.first.copyWith(title: 'other'));
    await tester.pump(const Duration(seconds: 3));
    expect(seriesPuts, hasLength(1));

    // A new edit of series.json does retry it.
    seriesStatus = 200;
    notifier.updateSeries(_state.series.first.copyWith(name: 'again'));
    await tester.pump(const Duration(seconds: 3));
    expect(seriesPuts, hasLength(2));
    expect(c.read(saveFailuresProvider), isEmpty);

    c.dispose();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a manual save retries a permanently rejected file',
      (tester) async {
    final c = make();
    c.read(contentStateProvider.notifier)
        .updateSeries(_state.series.first.copyWith(name: 'renamed'));
    await tester.pump(const Duration(seconds: 3));
    expect(seriesPuts, hasLength(1));

    seriesStatus = 200;
    final ok =
        await c.read(autoSaveControllerProvider.notifier).flushPendingSaves();
    expect(ok, isTrue);
    expect(seriesPuts, hasLength(2));
    expect(c.read(saveFailuresProvider), isEmpty);

    c.dispose();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a 500 stays retryable by later validation runs', (tester) async {
    final c = make();
    seriesStatus = 500;
    final notifier = c.read(contentStateProvider.notifier);
    notifier.updateSeries(_state.series.first.copyWith(name: 'renamed'));
    await tester.pump(const Duration(seconds: 3));
    expect(seriesPuts, hasLength(1));
    expect(c.read(saveFailuresProvider)['data/series.json']!.isPermanent,
        isFalse);

    seriesStatus = 200;
    notifier.updateBook(_state.books.first.copyWith(title: 'other'));
    await tester.pump(const Duration(seconds: 3));
    expect(seriesPuts, hasLength(2));

    c.dispose();
    await tester.pump(const Duration(seconds: 3));
  });
}
