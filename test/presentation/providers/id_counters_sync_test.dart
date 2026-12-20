import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/id_counters.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/json_parser.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';

const _health = '{"status":"ok","assetsRoot":"/x","readWrite":true}';
const _countersPath = '/api/files/data/id_counters.json';
const _seriesPath = '/api/files/data/series.json';
const _serverCounters =
    '{"last_series_id":4,"last_book_id":3,"last_level_id":20,"last_question_id":189}';

class _ControlledConnectivity extends ServerConnectivityNotifier {
  _ControlledConnectivity(super.ref);
  void set(ServerConnectivity s) => state = s;
}

ContentState _lowIdContent() {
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

void main() {
  late bool serverUp;
  late Future<http.Response> Function() countersGet;
  late Map<String, String> puts;
  late int countersGets;
  late ProviderContainer container;

  setUp(() {
    serverUp = false;
    puts = {};
    countersGets = 0;
    countersGet = () async => http.Response(_serverCounters, 200,
        headers: {'etag': '"counters-v1"'});
    final mock = MockClient((r) async {
      if (!serverUp) throw http.ClientException('connection refused');
      if (r.url.path == '/api/health') return http.Response(_health, 200);
      if (r.method == 'GET' && r.url.path == _countersPath) {
        countersGets++;
        return countersGet();
      }
      // POST creates a file (id_counters.json after a 404, follow-up 2);
      // this server never has one, so it always succeeds.
      if (r.method == 'PUT' || r.method == 'POST') {
        if (r.method == 'PUT' && r.url.path == _countersPath) {
          expect(r.headers['if-match'], '"counters-v1"');
        }
        puts[r.url.path] = r.body;
        return http.Response('{"success":true}', 200);
      }
      return http.Response('{"error":"nf"}', 404);
    });
    container = ProviderContainer(overrides: [
      assetServerClientProvider
          .overrideWithValue(AssetServerClient(client: mock)),
      serverConnectivityProvider
          .overrideWith((ref) => _ControlledConnectivity(ref)),
    ]);
    addTearDown(container.dispose);
    container.read(autoLoadProvider);
    container.read(autoSaveControllerProvider);
  });

  _ControlledConnectivity connectivity() =>
      container.read(serverConnectivityProvider.notifier)
          as _ControlledConnectivity;

  Future<void> seedLocalAndConnect() async {
    await pumpEventQueue();
    final local = _lowIdContent();
    container.read(autoLoadProvider.notifier).markSessionLoaded();
    container.read(contentStateProvider.notifier).importContent(local);
    container.read(savedBaselineProvider.notifier).state = local;
    serverUp = true;
    connectivity().set(ServerConnectivity.connected);
  }

  test('connecting merges the server counters before any save', () async {
    await seedLocalAndConnect();
    await pumpEventQueue();

    expect(container.read(contentStateProvider).idCounters,
        const IdCounters(series: 4, book: 3, level: 20, question: 189));
    // New ids issued after connecting sit above the server's counters.
    expect(container.read(contentStateProvider.notifier).nextQuestionId, 190);
    expect(puts, isEmpty);
  });

  test('a flush racing the in-flight counters GET writes the merged value',
      () async {
    final gate = Completer<http.Response>();
    countersGet = () => gate.future;
    await seedLocalAndConnect();
    await pumpEventQueue();

    final flush = container
        .read(autoSaveControllerProvider.notifier)
        .flushPendingSaves(allFiles: true);
    await pumpEventQueue();
    expect(puts.keys, isNot(contains(_countersPath)),
        reason: 'counters must wait for the server value');

    gate.complete(http.Response(_serverCounters, 200,
        headers: {'etag': '"counters-v1"'}));
    await flush;

    expect(countersGets, 1, reason: 'the eager merge and the flush share it');
    expect(jsonDecode(puts[_countersPath]!)['last_question_id'], 189);
  });

  test('a 404 for the counters file writes the local counters', () async {
    countersGet = () async => http.Response('{"error":"nf"}', 404);
    await seedLocalAndConnect();
    await pumpEventQueue();

    await container
        .read(autoSaveControllerProvider.notifier)
        .flushPendingSaves(allFiles: true);

    expect(jsonDecode(puts[_countersPath]!), {
      'last_series_id': 1,
      'last_book_id': 1,
      'last_level_id': 1,
      'last_question_id': 3,
    });
    expect(container.read(saveStatusProvider), SaveStatus.saved);
  });

  test(
      'a failed counters GET skips only id_counters, reports a save error, '
      'and the next flush retries', () async {
    countersGet = () async => http.Response('{"error":"boom"}', 500);
    await seedLocalAndConnect();
    await pumpEventQueue();

    await container
        .read(autoSaveControllerProvider.notifier)
        .flushPendingSaves(allFiles: true);

    expect(puts.keys, isNot(contains(_countersPath)));
    expect(puts.keys, contains(_seriesPath));
    expect(container.read(saveStatusProvider), SaveStatus.error);
    expect(container.read(hasSaveErrorProvider), isTrue);
    expect(
        container.read(autoSaveControllerProvider.notifier).hasPendingSaves,
        isTrue);

    countersGet = () async => http.Response(_serverCounters, 200,
        headers: {'etag': '"counters-v1"'});
    await container
        .read(autoSaveControllerProvider.notifier)
        .flushPendingSaves();

    expect(jsonDecode(puts[_countersPath]!)['last_level_id'], 20);
    expect(container.read(saveStatusProvider), SaveStatus.saved);
  });

  test('malformed server counters are not overwritten', () async {
    countersGet = () async => http.Response('{"last_question_id":', 200);
    await seedLocalAndConnect();
    await pumpEventQueue();

    await container
        .read(autoSaveControllerProvider.notifier)
        .flushPendingSaves(allFiles: true);

    expect(puts.keys, isNot(contains(_countersPath)));
    expect(container.read(saveStatusProvider), SaveStatus.error);
  });

  test('a reconnect fetches the counters again', () async {
    await seedLocalAndConnect();
    await pumpEventQueue();
    expect(countersGets, 1);

    connectivity().set(ServerConnectivity.disconnected);
    countersGet = () async => http.Response(
        '{"last_series_id":4,"last_book_id":3,"last_level_id":20,"last_question_id":250}',
        200);
    connectivity().set(ServerConnectivity.connected);
    await pumpEventQueue();

    expect(countersGets, 2);
    expect(container.read(contentStateProvider).idCounters.question, 250);
  });
}
