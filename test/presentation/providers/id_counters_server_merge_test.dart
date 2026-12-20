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

// Question ids are permanent. If the server was unreachable at startup and the
// session was seeded from a ZIP (or built locally) with low or missing
// counters, "Save to Server" must not lower data/id_counters.json below what
// the server already recorded, or deleted ids would be handed out again.

const _health = '{"status":"ok","assetsRoot":"/x","readWrite":true}';
const _countersPath = '/api/files/data/id_counters.json';
const _serverCounters =
    '{"last_series_id":4,"last_book_id":3,"last_level_id":20,"last_question_id":189}';

class _ControlledConnectivity extends ServerConnectivityNotifier {
  _ControlledConnectivity(super.ref);
  void set(ServerConnectivity s) => state = s;
}

/// Content whose highest question id is 3 (series 1, book 1, level 1).
ContentState _lowIdContent({IdCounters counters = IdCounters.zero}) {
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
    idCounters: counters,
  );
}

void main() {
  late bool serverUp;
  late Map<String, String> puts;
  late ProviderContainer container;

  setUp(() {
    serverUp = false;
    puts = {};
    final mock = MockClient((r) async {
      if (!serverUp) throw http.ClientException('connection refused');
      if (r.url.path == '/api/health') return http.Response(_health, 200);
      if (r.method == 'GET' && r.url.path == _countersPath) {
        return http.Response(_serverCounters, 200,
            headers: {'content-type': 'application/json', 'etag': '"counters-v1"'});
      }
      if (r.method == 'PUT') {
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

  /// Brings the server back and runs "Save to Server"; returns the counters
  /// that were PUT.
  Future<Map<String, dynamic>> reconnectAndSaveAll() async {
    await pumpEventQueue();
    expect(container.read(serverConnectivityProvider),
        ServerConnectivity.disconnected);
    serverUp = true;
    (container.read(serverConnectivityProvider.notifier)
            as _ControlledConnectivity)
        .set(ServerConnectivity.connected);
    await pumpEventQueue();
    await container
        .read(autoSaveControllerProvider.notifier)
        .flushPendingSaves(allFiles: true);
    expect(puts.keys, contains(_countersPath));
    return jsonDecode(puts[_countersPath]!) as Map<String, dynamic>;
  }

  test('save-all after an offline ZIP import keeps counters at the server value',
      () async {
    await pumpEventQueue();
    final imported = _lowIdContent();
    container.read(autoLoadProvider.notifier).markSessionLoaded();
    container.read(contentStateProvider.notifier).importContent(imported);
    container.read(savedBaselineProvider.notifier).state = imported;
    container.read(autoSaveControllerProvider.notifier).queueAllFiles();

    final written = await reconnectAndSaveAll();

    expect(written['last_series_id'], greaterThanOrEqualTo(4));
    expect(written['last_book_id'], greaterThanOrEqualTo(3));
    expect(written['last_level_id'], greaterThanOrEqualTo(20));
    expect(written['last_question_id'], greaterThanOrEqualTo(189));
  });

  test(
      'first connect with local content (no ZIP flag) still keeps server counters on save-all',
      () async {
    await pumpEventQueue();
    final local = _lowIdContent();
    container.read(contentStateProvider.notifier).importContent(local);
    container.read(savedBaselineProvider.notifier).state = local;

    final written = await reconnectAndSaveAll();

    expect(written['last_series_id'], greaterThanOrEqualTo(4));
    expect(written['last_book_id'], greaterThanOrEqualTo(3));
    expect(written['last_level_id'], greaterThanOrEqualTo(20));
    expect(written['last_question_id'], greaterThanOrEqualTo(189));
  });

  test('local counters higher than the server keep their higher values',
      () async {
    await pumpEventQueue();
    final imported = _lowIdContent(
        counters: const IdCounters(
            series: 9, book: 8, level: 50, question: 400));
    container.read(autoLoadProvider.notifier).markSessionLoaded();
    container.read(contentStateProvider.notifier).importContent(imported);
    container.read(savedBaselineProvider.notifier).state = imported;
    container.read(autoSaveControllerProvider.notifier).queueAllFiles();

    final written = await reconnectAndSaveAll();

    expect(written, {
      'last_series_id': 9,
      'last_book_id': 8,
      'last_level_id': 50,
      'last_question_id': 400,
    });
  });
}
