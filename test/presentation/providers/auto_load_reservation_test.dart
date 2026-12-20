import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/id_counters_sync_providers.dart';

import '../../helpers/fake_asset_server.dart';

class _Connected extends StateNotifier<ServerConnectivity>
    implements ServerConnectivityNotifier {
  _Connected() : super(ServerConnectivity.connected);
}

ProviderContainer _openTab(FakeAssetServer server) {
  final tab = ProviderContainer(
    overrides: [
      assetServerClientProvider.overrideWithValue(
        AssetServerClient(client: server.client),
      ),
      serverConnectivityProvider.overrideWith((ref) => _Connected()),
    ],
  );
  addTearDown(tab.dispose);
  tab.read(autoLoadProvider);
  return tab;
}

FakeAssetServer _legacyServer() {
  const question = {
    'question_text': 'Q',
    'option_a': 'a',
    'option_b': 'b',
    'option_c': 'c',
    'option_d': 'd',
    'correct_option': 'A',
  };
  return FakeAssetServer()
    ..seed(
      'data/series.json',
      '[{"id":1,"name":"S","sort_order":1,"is_locked":false,"icon_emoji":"x"}]',
    )
    ..seed(
      'data/books.json',
      '[{"id":1,"series_id":1,"title":"B","description":"D","book_order":1,"content_file":"book_1.json","asset_image":"assets/images/book_1/c.webp"}]',
    )
    ..seed('data/rewards.json', '[]')
    ..seed('data/hadiths.json', '[]')
    ..seed(idCountersApiPath, '{"last_question_id":100,"last_level_id":20}')
    ..seed(
      'data/content/book_1.json',
      jsonEncode({
        'levels': [
          {
            'id': 1,
            'book_id': 1,
            'category_name': 'C',
            'level_order': 1,
            'title': 'L',
            'unlock_score': 0,
            'questions': [
              question,
              {...question, 'id': 77},
              question,
            ],
          },
        ],
      }),
    );
}

void main() {
  test(
    'two connected tabs reserve distinct legacy IDs before publishing their loaded state',
    () async {
      final unguardedWrites = <String>[];
      final server = _legacyServer()
        ..intercept = (request) async {
          if (request.method == 'PUT' &&
              request.url.path.endsWith(idCountersApiPath) &&
              !request.headers.containsKey('if-match')) {
            unguardedWrites.add(request.body);
          }
          return null;
        };
      final tabs = [_openTab(server), _openTab(server)];
      await pumpEventQueue();
      final issued = <int>[];
      for (final tab in tabs) {
        expect(tab.read(autoLoadProvider), AutoLoadStatus.loaded);
        final questions = tab
            .read(contentStateProvider)
            .contentFiles['book_1.json']!
            .single
            .questions;
        expect(questions[1].id, 77);
        issued.addAll([questions.first.id!, questions.last.id!]);
        expect(
          tab
              .read(savedBaselineProvider)!
              .contentFiles['book_1.json']!
              .single
              .questions
              .first
              .id,
          isNull,
        );
      }
      expect(issued, unorderedEquals([101, 102, 103, 104]));
      expect(unguardedWrites, isEmpty);
      expect(server.json(idCountersApiPath)['last_question_id'], 104);
      expect(server.json(idCountersApiPath)['last_level_id'], 20);
    },
  );

  test(
    'legacy IDs start above used IDs even if the server has no counters file',
    () async {
      final server = _legacyServer();
      server.files.remove(idCountersApiPath);
      final tab = _openTab(server);
      await pumpEventQueue();
      expect(tab.read(autoLoadProvider), AutoLoadStatus.loaded);
      expect(
        tab
            .read(contentStateProvider)
            .contentFiles['book_1.json']!
            .single
            .questions
            .map((q) => q.id),
        [78, 77, 79],
      );
      expect(server.log, contains('POST $idCountersApiPath'));
      expect(server.json(idCountersApiPath)['last_question_id'], 79);
    },
  );

  test(
    'auto-load refuses to reserve legacy IDs when existing counters lack an ETag',
    () async {
      final server = _legacyServer();
      server.intercept = (request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith(idCountersApiPath)) {
          return http.Response(server.files[idCountersApiPath]!, 200);
        }
        return null;
      };
      final tab = _openTab(server);
      await pumpEventQueue();

      expect(server.log, isNot(contains('PUT $idCountersApiPath')));
      expect(server.log, isNot(contains('POST $idCountersApiPath')));
      expect(tab.read(autoLoadProvider), AutoLoadStatus.failed);
      expect(tab.read(autoLoadErrorProvider)?.serverReachable, isTrue);
      expect(tab.read(contentStateProvider).contentFiles, isEmpty);
      expect(tab.read(savedBaselineProvider), isNull);
    },
  );

  test(
    'refused reservation fails auto-load without publishing unreserved questions',
    () async {
      final server = _legacyServer()
        ..intercept = (request) async =>
            request.method == 'PUT' &&
                request.url.path.endsWith(idCountersApiPath)
            ? http.Response('{"error":"read only"}', 500)
            : null;
      final tab = _openTab(server);
      final published = <String>[];
      tab.listen(contentStateProvider, (_, next) {
        published.addAll(next.contentFiles.keys);
      });
      await pumpEventQueue();
      expect(tab.read(autoLoadProvider), AutoLoadStatus.failed);
      expect(published, isEmpty);
      expect(tab.read(autoLoadErrorProvider)?.serverReachable, isTrue);
      expect(tab.read(contentStateProvider).contentFiles, isEmpty);
      expect(tab.read(savedBaselineProvider), isNull);
      expect(server.writes, isEmpty);
    },
  );
}
