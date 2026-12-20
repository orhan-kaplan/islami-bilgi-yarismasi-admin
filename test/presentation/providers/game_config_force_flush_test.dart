import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_providers.dart';

/// Connectivity that is already `connected` when first read, so the load
/// provider starts its GET synchronously without health polling races.
class _ConnectedConnectivity extends ServerConnectivityNotifier {
  _ConnectedConnectivity(super.ref) {
    state = ServerConnectivity.connected;
  }
}

const _gameConfigPath = '/api/files/data/game_config.json';

void main() {
  late List<http.Request> puts;

  ProviderContainer createContainer(
      Future<http.Response> Function(http.Request) onGameConfigGet) {
    final mock = MockClient((r) async {
      if (r.url.path == '/api/health') {
        return http.Response(
            '{"status":"ok","assetsRoot":"/x","readWrite":true}', 200);
      }
      if (r.method == 'GET' && r.url.path == _gameConfigPath) {
        return onGameConfigGet(r);
      }
      if (r.method == 'PUT') {
        puts.add(r);
        return http.Response('{"success":true}', 200);
      }
      return http.Response('{"error":"nf"}', 404);
    });
    final container = ProviderContainer(overrides: [
      assetServerClientProvider
          .overrideWithValue(AssetServerClient(client: mock)),
      serverConnectivityProvider
          .overrideWith((ref) => _ConnectedConnectivity(ref)),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  List<http.Request> gameConfigPuts() =>
      puts.where((r) => r.url.path == _gameConfigPath).toList();

  setUp(() => puts = []);

  group('force flush of game_config.json', () {
    test('does not PUT defaults when the stored file is malformed JSON',
        () async {
      final container = createContainer((_) async => http.Response(
          '{"quiz":{"lives":5,"points_per_correct":25,},}', 200));
      container.read(gameConfigAutoSaveProvider);
      await pumpEventQueue();
      expect(container.read(gameConfigLoadProvider),
          GameConfigLoadStatus.failed);

      await container
          .read(gameConfigAutoSaveProvider.notifier)
          .flushPendingSave(force: true);

      expect(gameConfigPuts(), isEmpty);
    });

    test('does not PUT defaults when the load failed with a server error',
        () async {
      final container =
          createContainer((_) async => http.Response('{"error":"boom"}', 500));
      container.read(gameConfigAutoSaveProvider);
      await pumpEventQueue();
      expect(container.read(gameConfigLoadProvider),
          GameConfigLoadStatus.failed);

      await container
          .read(gameConfigAutoSaveProvider.notifier)
          .flushPendingSave(force: true);

      expect(gameConfigPuts(), isEmpty);
    });

    test('does not PUT defaults while the initial load is still in flight',
        () async {
      final pendingGet = Completer<http.Response>();
      final container = createContainer((_) => pendingGet.future);
      container.read(gameConfigAutoSaveProvider);
      await pumpEventQueue();
      expect(container.read(gameConfigLoadProvider),
          GameConfigLoadStatus.loading);

      await container
          .read(gameConfigAutoSaveProvider.notifier)
          .flushPendingSave(force: true);

      expect(gameConfigPuts(), isEmpty);
      // Let the pending GET finish so nothing dangles after the test.
      pendingGet.complete(http.Response('{}', 404));
      await pumpEventQueue();
    });

    test('PUTs the edited config after a successful load', () async {
      final container = createContainer((_) async =>
          http.Response('{"quiz":{"lives":5}}', 200, headers: {'etag': '"config-v1"'}));
      container.read(gameConfigAutoSaveProvider);
      await pumpEventQueue();
      expect(container.read(gameConfigLoadProvider),
          GameConfigLoadStatus.loaded);

      final notifier = container.read(gameConfigProvider.notifier);
      final current = container.read(gameConfigProvider);
      notifier.importContent(
          current.copyWith(quiz: current.quiz.copyWith(lives: 7)));

      await container
          .read(gameConfigAutoSaveProvider.notifier)
          .flushPendingSave(force: true);

      final sent = gameConfigPuts();
      expect(sent, hasLength(1));
      expect(sent.single.headers['if-match'], '"config-v1"');
      final quiz = (jsonDecode(sent.single.body) as Map)['quiz'] as Map;
      expect(quiz['lives'], 7);
    });
  });
}
