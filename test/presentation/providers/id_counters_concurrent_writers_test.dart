import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/json_parser.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';

import '../../helpers/file_versions.dart';

// A2: two tabs / two writers share data/id_counters.json. The admin merged the
// server counters once per connection, then PUT unconditionally, so a tab that
// connected earlier lowered what the other tab had recorded since.

const _health = '{"status":"ok","assetsRoot":"/x","readWrite":true}';
const _countersPath = '/api/files/data/id_counters.json';

class _ControlledConnectivity extends ServerConnectivityNotifier {
  _ControlledConnectivity(super.ref);
  void set(ServerConnectivity s) => state = s;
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

const _newQuestion = QuestionModel(
  questionText: 'n',
  optionA: 'a',
  optionB: 'b',
  optionC: 'c',
  optionD: 'd',
  correctOption: 'A',
  type: 'multiple_choice',
);

void main() {
  late bool serverUp;
  late Map<String, dynamic> serverCounters;
  late int version;
  late List<http.Request> counterPuts;
  late ProviderContainer container;

  String etag() => '"v$version"';

  void otherWriterRaises({required int question, int level = 20}) {
    serverCounters = {
      'last_series_id': 1,
      'last_book_id': 1,
      'last_level_id': level,
      'last_question_id': question,
    };
    version++;
  }

  setUp(() {
    serverUp = false;
    version = 1;
    counterPuts = [];
    serverCounters = {
      'last_series_id': 1,
      'last_book_id': 1,
      'last_level_id': 20,
      'last_question_id': 189,
    };
    final mock = MockClient((r) async {
      if (!serverUp) throw http.ClientException('connection refused');
      if (r.url.path == '/api/health') return http.Response(_health, 200);
      if (r.url.path == _countersPath) {
        if (r.method == 'GET') {
          return http.Response(jsonEncode(serverCounters), 200,
              headers: {'content-type': 'application/json', 'etag': etag()});
        }
        if (r.method == 'PUT') {
          counterPuts.add(r);
          final ifMatch = r.headers['if-match'];
          if (ifMatch != null && ifMatch != etag()) {
            return http.Response('{"error":"precondition failed"}', 412);
          }
          serverCounters = jsonDecode(r.body) as Map<String, dynamic>;
          version++;
          return http.Response('{"success":true}', 200,
              headers: {'etag': etag()});
        }
      }
      if (r.method == 'PUT') return http.Response('{"success":true}', 200);
      return http.Response('{"error":"nf"}', 404);
    });
    container = ProviderContainer(overrides: [
      replaceableFiles,
      assetServerClientProvider
          .overrideWithValue(AssetServerClient(client: mock)),
      serverConnectivityProvider
          .overrideWith((ref) => _ControlledConnectivity(ref)),
    ]);
    addTearDown(container.dispose);
    container.read(autoLoadProvider);
    container.read(autoSaveControllerProvider);
  });

  /// Connects with local content, so the first counters merge happens, then
  /// lets another writer raise the server counters and edits locally.
  Future<void> connectThenOtherWriterRaises() async {
    await pumpEventQueue();
    final local = _content();
    container.read(contentStateProvider.notifier).importContent(local);
    container.read(savedBaselineProvider.notifier).state = local;
    serverUp = true;
    (container.read(serverConnectivityProvider.notifier)
            as _ControlledConnectivity)
        .set(ServerConnectivity.connected);
    await pumpEventQueue();

    otherWriterRaises(question: 300, level: 40);

    container
        .read(contentStateProvider.notifier)
        .addQuestion('book_1.json', 1, _newQuestion);
    await container
        .read(autoSaveControllerProvider.notifier)
        .flushPendingSaves(allFiles: true);
    await pumpEventQueue();
  }

  test('a write never lowers counters another writer raised after our merge',
      () async {
    await connectThenOtherWriterRaises();

    expect(serverCounters['last_question_id'], greaterThanOrEqualTo(300));
    expect(serverCounters['last_level_id'], greaterThanOrEqualTo(40));
  });

  test('the counters write is conditional on the ETag it last read', () async {
    await connectThenOtherWriterRaises();

    expect(counterPuts, isNotEmpty);
    expect(counterPuts.first.headers['if-match'], isNotNull,
        reason: 'id_counters.json must be written with If-Match');
  });

  test('a 412 on the counters write is recovered by re-merging and retrying',
      () async {
    await pumpEventQueue();
    final local = _content();
    container.read(contentStateProvider.notifier).importContent(local);
    container.read(savedBaselineProvider.notifier).state = local;
    serverUp = true;
    (container.read(serverConnectivityProvider.notifier)
            as _ControlledConnectivity)
        .set(ServerConnectivity.connected);
    await pumpEventQueue();

    container
        .read(contentStateProvider.notifier)
        .addQuestion('book_1.json', 1, _newQuestion);
    otherWriterRaises(question: 500, level: 60);
    await container
        .read(autoSaveControllerProvider.notifier)
        .flushPendingSaves(allFiles: true);
    await pumpEventQueue();

    expect(serverCounters['last_question_id'], greaterThanOrEqualTo(500));
    expect(serverCounters['last_level_id'], greaterThanOrEqualTo(60));
    // The local edit's own question id is still recorded.
    expect(serverCounters['last_question_id'],
        greaterThanOrEqualTo(container.read(contentStateProvider).idCounters.question));
    expect(container.read(autoSaveControllerProvider.notifier).hasPendingSaves,
        isFalse);
  });
}
