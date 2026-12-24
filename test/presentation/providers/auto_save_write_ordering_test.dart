import 'dart:async';
import 'dart:convert';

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

// A4: one in-flight PUT per path, and the last write carries the latest state.
// A16: a removed content file is only deleted once books.json may be saved.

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
          name: 'v0',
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
  late List<http.Request> requests;
  late ProviderContainer container;
  late Future<http.Response> Function(http.Request) respond;

  setUp(() {
    requests = [];
    respond = (_) async => http.Response('{"success":true}', 200);
    container = ProviderContainer(overrides: [
      replaceableFiles,
      assetServerClientProvider.overrideWithValue(AssetServerClient(
        client: MockClient((r) async {
          requests.add(r);
          return respond(r);
        }),
      )),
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

  void renameSeries(String name) {
    container.read(contentStateProvider.notifier).updateSeries(
        container.read(contentStateProvider).series.first.copyWith(name: name));
  }

  test('A4: overlapping saves of one path never run concurrently and the '
      'latest state is written last', () async {
    final gate = Completer<void>();
    var inFlight = 0;
    var maxInFlight = 0;
    var firstSeriesPut = true;
    final completedBodies = <String>[];

    respond = (r) async {
      if (r.method == 'PUT' && r.url.path.endsWith('data/series.json')) {
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        if (firstSeriesPut) {
          firstSeriesPut = false;
          await gate.future;
        }
        inFlight--;
        completedBodies.add(utf8.decode(r.bodyBytes));
      }
      return http.Response('{"success":true}', 200);
    };

    renameSeries('v1');
    final first = controller().flushPendingSaves();
    await pumpEventQueue();

    renameSeries('v2');
    final second = controller().flushPendingSaves();
    await pumpEventQueue();

    expect(maxInFlight, 1,
        reason: 'the second save must wait for the first to finish');

    gate.complete();
    await Future.wait([first, second]);
    await pumpEventQueue();

    expect(completedBodies, isNotEmpty);
    expect(completedBodies.last, contains('v2'),
        reason: 'the last write to the server must carry the latest state');
    expect(container.read(savedBaselineProvider)!.series.first.name, 'v2');
    expect(container.read(isDirtyProvider), isFalse);
  });

  group('A16 removed content file deletion is gated by books.json', () {
    bool deletedBook2() => requests.any((r) =>
        r.method == 'DELETE' && r.url.path.endsWith('data/content/book_2.json'));

    test('no DELETE while books.json is blocked by a validation error',
        () async {
      final notifier = container.read(contentStateProvider.notifier);
      expect(notifier.deleteBook(2), isTrue);
      // Break books.json: an empty required field is an error-level issue.
      notifier.updateBook(
          container.read(contentStateProvider).books.first.copyWith(title: ''));

      await controller().flushPendingSaves();

      expect(
        requests.any((r) =>
            r.method == 'PUT' && r.url.path.endsWith('data/books.json')),
        isFalse,
        reason: 'precondition: books.json is blocked',
      );
      expect(deletedBook2(), isFalse,
          reason: 'books.json still lists the file on the server');
    });

    test('the DELETE goes through once books.json may be saved', () async {
      final notifier = container.read(contentStateProvider.notifier);
      notifier.deleteBook(2);
      notifier.updateBook(
          container.read(contentStateProvider).books.first.copyWith(title: ''));
      await controller().flushPendingSaves();

      notifier.updateBook(container
          .read(contentStateProvider)
          .books
          .first
          .copyWith(title: 'Fixed'));
      await controller().flushPendingSaves();

      expect(deletedBook2(), isTrue);
    });
  });
}
