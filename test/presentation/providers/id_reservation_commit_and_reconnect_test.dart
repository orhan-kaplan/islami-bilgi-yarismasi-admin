import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/id_counters.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/id_counters_sync_providers.dart';

import '../../helpers/fake_asset_server.dart';

// Re-review of the id reservation: committing reserved ids (2), reconnecting
// while a refresh is in flight (3), and the placeholder baseline (4).

const _countersPath = 'data/id_counters.json';

class _Connectivity extends ServerConnectivityNotifier {
  _Connectivity(super.ref);
  void set(ServerConnectivity s) => state = s;
}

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

const _q = QuestionModel(
  questionText: 'n',
  optionA: 'a',
  optionB: 'b',
  optionC: 'c',
  optionD: 'd',
  correctOption: 'A',
  type: 'multiple_choice',
);

ContentState _content() => const ContentState(
      series: [
        SeriesModel(
          id: 1,
          name: 'S',
          sortOrder: 1,
          isLocked: false,
          iconEmoji: 'x',
        ),
      ],
      books: [
        BookModel(
          id: 1,
          title: 'B1',
          description: 'd',
          assetImage: 'assets/images/book_1/c.webp',
          bookOrder: 1,
          seriesId: 1,
          contentFile: 'book_1.json',
        ),
        BookModel(
          id: 2,
          title: 'B2',
          description: 'd',
          assetImage: 'assets/images/book_2/c.webp',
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
            categoryName: 'c',
            levelOrder: 1,
            title: 'L',
            unlockScore: 0,
            questions: [],
          ),
        ],
        'book_2.json': [],
      },
      rewards: [],
      hadiths: [],
    );

String _counters({int level = 20, int q = 189}) => jsonEncode({
      'last_series_id': 1,
      'last_book_id': 2,
      'last_level_id': level,
      'last_question_id': q,
    });

Future<ProviderContainer> _tab(FakeAssetServer server,
    {bool connect = true}) async {
  final container = ProviderContainer(overrides: [
    assetServerClientProvider
        .overrideWithValue(AssetServerClient(client: server.client)),
    isServerConnectedProvider.overrideWithValue(true),
    serverConnectivityProvider.overrideWith((ref) => _Connectivity(ref)),
  ]);
  addTearDown(container.dispose);
  container.read(contentStateProvider.notifier).importContent(_content());
  container.read(serverIdCountersSyncProvider);
  if (connect) {
    (container.read(serverConnectivityProvider.notifier) as _Connectivity)
        .set(ServerConnectivity.connected);
    await pumpEventQueue();
  }
  return container;
}

void main() {
  group('2: committing reserved ids stores exactly those ids', () {
    test('an atomic batch consumes reservations once and ignores pasted ids',
        () async {
      final server = FakeAssetServer()..seed(_countersPath, _counters());
      final c = await _tab(server);
      final first = await c
          .read(serverIdCountersSyncProvider)
          .reserveIds(IdKind.question, count: 3);
      final notifier = c.read(contentStateProvider.notifier);
      var updates = 0;
      final subscription = c.listen(contentStateProvider, (_, _) => updates++);
      addTearDown(subscription.close);
      final ids = notifier.addQuestions('book_1.json', 1, [
        _q.copyWith(id: first),
        _q.copyWith(id: first + 1),
        _q.copyWith(id: first + 2),
        _q.copyWith(id: first),
        _q.copyWith(id: first + 999),
      ]);
      expect(updates, 1);
      expect(ids, [for (var i = 0; i < 5; i++) first + i]);
      expect(notifier.nextQuestionId, first + 5);
      expect(notifier.holdsReservation(IdKind.question, first), isFalse);
    });

    test('bulk add of 3 questions from two tabs: reserved, disjoint, kept',
        () async {
      final server = FakeAssetServer()..seed(_countersPath, _counters());
      final a = await _tab(server);
      final b = await _tab(server);

      Future<List<int>> bulk(ProviderContainer c) async {
        final first = await c
            .read(serverIdCountersSyncProvider)
            .reserveIds(IdKind.question, count: 3);
        final n = c.read(contentStateProvider.notifier);
        for (var i = 0; i < 3; i++) {
          n.addQuestion('book_1.json', 1, _q.copyWith(id: first + i));
        }
        return [
          for (final q in c
              .read(contentStateProvider)
              .contentFiles['book_1.json']!
              .single
              .questions)
            q.id!,
        ];
      }

      final stored = await Future.wait([bulk(a), bulk(b)]);

      expect(stored[0], hasLength(3));
      expect(stored[0].toSet().intersection(stored[1].toSet()), isEmpty,
          reason: 'two tabs stored the same question ids');
      for (final ids in stored) {
        expect(ids.first, greaterThan(189));
        expect(ids, [ids.first, ids.first + 1, ids.first + 2]);
      }
      expect(server.json(_countersPath)['last_question_id'],
          greaterThanOrEqualTo(stored.expand((e) => e).reduce((x, y) => x > y ? x : y)));
    });

    test('single addQuestion keeps the id reserved for it, ids differ',
        () async {
      final server = FakeAssetServer()..seed(_countersPath, _counters());
      final a = await _tab(server);
      final b = await _tab(server);

      Future<int> create(ProviderContainer c) async {
        final id = await c
            .read(serverIdCountersSyncProvider)
            .reserveIds(IdKind.question);
        final stored = c
            .read(contentStateProvider.notifier)
            .addQuestion('book_1.json', 1, _q.copyWith(id: id));
        expect(stored, id, reason: 'addQuestion replaced the reserved id');
        return id;
      }

      final ids = await Future.wait([create(a), create(b)]);
      expect(ids[0], isNot(ids[1]));
    });

    test('addLevel keeps the id reserved for it, ids differ across tabs',
        () async {
      final server = FakeAssetServer()..seed(_countersPath, _counters());
      final a = await _tab(server);
      final b = await _tab(server);

      Future<int> create(ProviderContainer c) async {
        final id = await c
            .read(serverIdCountersSyncProvider)
            .reserveIds(IdKind.level);
        final stored = c.read(contentStateProvider.notifier).addLevel(
              'book_1.json',
              LevelModel(
                id: id,
                bookId: 1,
                categoryName: 'c',
                levelOrder: 2,
                title: 'New',
                unlockScore: 0,
                questions: const [],
              ),
            );
        expect(stored, id, reason: 'addLevel replaced the reserved id');
        return id;
      }

      final ids = await Future.wait([create(a), create(b)]);
      expect(ids[0], isNot(ids[1]));
      expect(ids[0], greaterThan(20));
    });
  });

  group('3: reconnect while a refresh is in flight', () {
    test('the reconnect merges afresh and a reservation after it succeeds',
        () async {
      final server = FakeAssetServer()..seed(_countersPath, _counters());
      var gets = 0;
      final gate = Completer<void>();
      server.intercept = (r) async {
        if (r.method == 'GET' && r.url.path == '/api/files/$_countersPath') {
          gets++;
          if (gets == 1) return http.Response('{"error":"boom"}', 500);
          if (gets == 2) await gate.future;
        }
        return null;
      };
      final tab = await _tab(server); // initial merge fails (GET #1)
      final sync = tab.read(serverIdCountersSyncProvider);
      final connectivity =
          tab.read(serverConnectivityProvider.notifier) as _Connectivity;

      sync.refreshIfStale(); // GET #2, held open
      await pumpEventQueue();
      expect(gets, 2, reason: 'precondition: a refresh is in flight');

      connectivity.set(ServerConnectivity.disconnected);
      connectivity.set(ServerConnectivity.connected);
      await pumpEventQueue();
      final reservation = sync.reserveIds(IdKind.question);
      await pumpEventQueue();

      try {
        expect(gets, greaterThanOrEqualTo(3),
            reason: 'the reconnect must start its own GET, not reuse the one '
                'that began before the connection dropped');
      } finally {
        gate.complete();
      }

      expect(await reservation, greaterThan(189),
          reason: 'reserveIds after a reconnect must not throw');
    });
  });

  group('4: placeholder baseline', () {
    Future<(FakeAssetServer, bool)> run({required bool booksWriteFails}) async {
      final server = FakeAssetServer()
        ..seed('data/books.json', '[]')
        ..seed('data/content/book_2.json', '{"levels":[]}');
      server.intercept = (r) async {
        if (booksWriteFails &&
            r.method == 'PUT' &&
            r.url.path == '/api/files/data/books.json') {
          return http.Response('{"error":"disk full"}', 500);
        }
        return null;
      };
      final container = ProviderContainer(overrides: [
        assetServerClientProvider
            .overrideWithValue(AssetServerClient(client: server.client)),
        isServerConnectedProvider.overrideWithValue(true),
        autoLoadProvider.overrideWith((ref) => _LoadedAutoLoad()),
      ]);
      addTearDown(container.dispose);
      container.read(contentStateProvider.notifier).importContent(_content());
      container.read(autoSaveControllerProvider);
      expect(container.read(savedBaselineProvider), isNull);

      final controller = container.read(autoSaveControllerProvider.notifier);
      controller.queueAllFiles(); // installs the empty placeholder baseline
      container.read(contentStateProvider.notifier).deleteBook(2);

      final ok = await controller.flushPendingSaves();
      return (server, ok);
    }

    test('a removed content file survives a failed books.json write',
        () async {
      final (server, ok) = await run(booksWriteFails: true);

      expect(ok, isFalse);
      expect(server.files, contains('data/content/book_2.json'),
          reason: 'books.json was never written, so the server still lists '
              'book_2.json');
    });

    test('the removed file is deleted once books.json was written', () async {
      final (server, ok) = await run(booksWriteFails: false);

      expect(ok, isTrue);
      expect(server.files, isNot(contains('data/content/book_2.json')));
    });
  });
}
