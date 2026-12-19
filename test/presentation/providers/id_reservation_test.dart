import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/id_counters.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/json_parser.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/id_counters_sync_providers.dart';

import '../../helpers/fake_asset_server.dart';

// Review follow-ups 1 and 2: two tabs sharing one server.
//
// Proposed API (named here so the implementation can match it), on
// [ServerIdCountersSync]:
//   Future<int> reserveNextQuestionId()
//   Future<int> reserveNextLevelId()
//   Future<int> reserveNextBookId()
//   Future<int> reserveNextSeriesId()
// Each reserves the id on the server (conditional write of the raised
// counter, re-read + max-merge + retry on 412/409) and returns the reserved
// id; the local counters are raised too. Callers commit the entity after it.

const _countersPath = 'data/id_counters.json';

class _Connectivity extends ServerConnectivityNotifier {
  _Connectivity(super.ref);
  void connect() => state = ServerConnectivity.connected;
}

ContentState _content() {
  final p = JsonParser();
  return ContentState(
    series: p.parseSeries(
        '[{"id":1,"name":"S","sort_order":1,"is_locked":false,"icon_emoji":"x"}]'),
    books: p.parseBooks(
        '[{"id":1,"title":"B","description":"d","asset_image":"assets/images/book_1/c.webp","book_order":1,"series_id":1,"content_file":"book_1.json"}]'),
    contentFiles: {
      'book_1.json': p.parseContentFile(
          '{"levels":[{"id":1,"book_id":1,"category_name":"c","level_order":1,"title":"L","questions":[{"id":3,"question_text":"q","option_a":"a","option_b":"b","option_c":"c","option_d":"d","correct_option":"A","explanation":"e","type":"multiple_choice"}]}]}'),
    },
    rewards: const [],
    hadiths: const [],
  );
}

String _counters({int series = 1, int book = 1, int level = 20, int q = 189}) =>
    jsonEncode({
      'last_series_id': series,
      'last_book_id': book,
      'last_level_id': level,
      'last_question_id': q,
    });

/// One browser tab: its own container, connected to the shared [server].
Future<ProviderContainer> _tab(FakeAssetServer server) async {
  final container = ProviderContainer(overrides: [
    assetServerClientProvider
        .overrideWithValue(AssetServerClient(client: server.client)),
    isServerConnectedProvider.overrideWithValue(true),
    serverConnectivityProvider.overrideWith((ref) => _Connectivity(ref)),
  ]);
  addTearDown(container.dispose);
  container.read(contentStateProvider.notifier).importContent(_content());
  container.read(serverIdCountersSyncProvider);
  (container.read(serverConnectivityProvider.notifier) as _Connectivity)
      .connect();
  await pumpEventQueue();
  return container;
}

Future<int> _reserve(ProviderContainer c, String kind) async {
  final dynamic sync = c.read(serverIdCountersSyncProvider);
  try {
    switch (kind) {
      case 'question':
        return await sync.reserveNextQuestionId() as int;
      case 'level':
        return await sync.reserveNextLevelId() as int;
      case 'book':
        return await sync.reserveNextBookId() as int;
      default:
        return await sync.reserveNextSeriesId() as int;
    }
  } on NoSuchMethodError {
    fail('ServerIdCountersSync.reserveNext${kind[0].toUpperCase()}'
        '${kind.substring(1)}Id() is not implemented');
  }
}

int _localCounter(ProviderContainer c, String kind) {
  final k = c.read(contentStateProvider).idCounters;
  return switch (kind) {
    'question' => k.question,
    'level' => k.level,
    'book' => k.book,
    _ => k.series,
  };
}

void main() {
  const keys = {
    'question': 'last_question_id',
    'level': 'last_level_id',
    'book': 'last_book_id',
    'series': 'last_series_id',
  };

  group('two tabs that merged recently never reserve the same id', () {
    for (final kind in keys.keys) {
      test('$kind ids differ and sit above the server counter', () async {
        final server = FakeAssetServer()..seed(_countersPath, _counters());
        final a = await _tab(server);
        final b = await _tab(server);
        final before = server.json(_countersPath)[keys[kind]] as int;

        final ids = await Future.wait([_reserve(a, kind), _reserve(b, kind)]);

        expect(ids[0], isNot(ids[1]),
            reason: 'both tabs were handed the same $kind id');
        expect(ids[0], greaterThan(before));
        expect(ids[1], greaterThan(before));
        expect(server.json(_countersPath)[keys[kind]],
            greaterThanOrEqualTo(ids.reduce((x, y) => x > y ? x : y)));
        expect(_localCounter(a, kind), greaterThanOrEqualTo(ids[0]));
        expect(_localCounter(b, kind), greaterThanOrEqualTo(ids[1]));
      });
    }

    test('three sequential reservations from alternating tabs are all unique',
        () async {
      final server = FakeAssetServer()..seed(_countersPath, _counters());
      final a = await _tab(server);
      final b = await _tab(server);
      final ids = <int>[
        await _reserve(a, 'question'),
        await _reserve(b, 'question'),
        await _reserve(a, 'question'),
      ];
      expect(ids.toSet(), hasLength(3));
    });
  });

  group('counters file missing on the server (404)', () {
    test('two tabs that both saw the 404 never lower each other\'s counters',
        () async {
      final server = FakeAssetServer();
      final a = await _tab(server);
      final b = await _tab(server);
      expect(server.files, isNot(contains(_countersPath)));

      a
          .read(contentStateProvider.notifier)
          .mergeIdCounters(const IdCounters(question: 50));
      b
          .read(contentStateProvider.notifier)
          .mergeIdCounters(const IdCounters(question: 20));

      await a.read(serverIdCountersSyncProvider).writeCounters();
      await b.read(serverIdCountersSyncProvider).writeCounters();

      final history = [
        for (final body in server.writes[_countersPath] ?? <String>[])
          (jsonDecode(body) as Map)['last_question_id'] as int,
      ];
      for (var i = 1; i < history.length; i++) {
        expect(history[i], greaterThanOrEqualTo(history[i - 1]),
            reason: 'counters went down: $history');
      }
      expect(server.json(_countersPath)['last_question_id'], 50);
    });

    test('the file is created with POST, not an unconditional PUT', () async {
      final server = FakeAssetServer();
      final a = await _tab(server);

      await a.read(serverIdCountersSyncProvider).writeCounters();

      final writes = server.log.where((l) => l.endsWith(_countersPath) &&
          (l.startsWith('PUT') || l.startsWith('POST')));
      expect(writes.first, startsWith('POST'),
          reason: 'only POST fails (409) when another tab created the file');
    });

    test('a 409 on creation is handled like a 412: re-read, merge, retry',
        () async {
      final server = FakeAssetServer();
      final a = await _tab(server);
      a
          .read(contentStateProvider.notifier)
          .mergeIdCounters(const IdCounters(question: 20));
      // Another tab creates the file between our 404 and our write.
      server.seed(_countersPath, _counters(q: 70));

      await a.read(serverIdCountersSyncProvider).writeCounters();

      expect(server.json(_countersPath)['last_question_id'], 70);
      expect(a.read(contentStateProvider).idCounters.question, 70);
    });
  });

  test('5b: concurrent stale refreshes share one GET of the counters file',
      () async {
    final server = FakeAssetServer()..seed(_countersPath, _counters());
    final tab = await _tab(server);
    final sync = tab.read(serverIdCountersSyncProvider);

    var gets = 0;
    final gate = Completer<void>();
    server.intercept = (r) async {
      if (r.method == 'GET' && r.url.path == '/api/files/$_countersPath') {
        gets++;
        await gate.future;
      }
      return null;
    };

    // `force` stands in for "the freshness window has passed".
    final refreshes = [
      sync.ensureMerged(force: true),
      sync.ensureMerged(force: true),
      sync.ensureMerged(force: true),
    ];
    await pumpEventQueue();
    expect(gets, 1, reason: 'one request in flight serves every caller');

    gate.complete();
    expect(await Future.wait(refreshes), [true, true, true]);
  });
}
