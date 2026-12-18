import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/id_counters.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_providers.dart';

class _ConnectedConnectivity extends ServerConnectivityNotifier {
  _ConnectedConnectivity(super.ref) {
    state = ServerConnectivity.connected;
  }
}

void main() {
  late List<http.Request> puts;
  late http.Response Function(http.Request) onGet;

  ProviderContainer createContainer() {
    final mock = MockClient((r) async {
      if (r.url.path == '/api/health') {
        return http.Response(
            '{"status":"ok","assetsRoot":"/x","readWrite":true}', 200);
      }
      if (r.method == 'PUT') {
        puts.add(r);
        return http.Response('{"success":true}', 200);
      }
      return onGet(r);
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

  setUp(() {
    puts = [];
    onGet = (_) => http.Response('{"error":"boom"}', 500);
  });

  test('unwritableSidecarFilesProvider names files whose load failed',
      () async {
    final container = createContainer();
    container.read(gameConfigLoadProvider);
    container.read(feedbackLoadProvider);
    await pumpEventQueue();

    expect(container.read(unwritableSidecarFilesProvider),
        ['game_config.json', 'feedback.json']);

    container.read(gameConfigLoadProvider.notifier).markLoaded();
    expect(container.read(unwritableSidecarFilesProvider), ['feedback.json']);
  });

  test('a missing feedback.json (404) is writable, a failed read is not',
      () async {
    onGet = (r) => r.url.path.endsWith('feedback.json')
        ? http.Response('{"error":"nf"}', 404)
        : http.Response('{"error":"boom"}', 500);
    final container = createContainer();
    container.read(feedbackLoadProvider);
    container.read(gameConfigLoadProvider);
    await pumpEventQueue();

    expect(container.read(feedbackLoadProvider), FeedbackLoadStatus.empty);
    expect(container.read(feedbackWritableProvider), isTrue);
    expect(container.read(gameConfigWritableProvider), isFalse);
  });

  test('debounced game_config save is skipped once a reload has failed',
      () async {
    var failGets = false;
    onGet = (r) => failGets
        ? http.Response('{"error":"boom"}', 500)
        : http.Response('{"quiz":{"lives":5}}', 200);
    final container = createContainer();
    container.read(gameConfigAutoSaveProvider);
    await pumpEventQueue();
    expect(container.read(gameConfigLoadProvider),
        GameConfigLoadStatus.loaded);

    // An edit schedules a debounced save; then "Reload from Server" fails.
    final notifier = container.read(gameConfigProvider.notifier);
    final current = container.read(gameConfigProvider);
    notifier.importContent(
        current.copyWith(quiz: current.quiz.copyWith(lives: 6)));
    failGets = true;
    await container
        .read(gameConfigLoadProvider.notifier)
        .performLoad(force: true);
    expect(container.read(gameConfigLoadProvider),
        GameConfigLoadStatus.failed);

    await Future<void>.delayed(const Duration(milliseconds: 2200));

    expect(puts.where((r) => r.url.path.endsWith('game_config.json')),
        isEmpty);
    expect(
        container.read(gameConfigAutoSaveProvider.notifier).hasPendingChange,
        isTrue,
        reason: 'the edit stays queued for when the config is writable');
  });

  test('feedback force flush is skipped after a failed load', () async {
    final container = createContainer();
    container.read(feedbackAutoSaveProvider);
    await pumpEventQueue();
    expect(container.read(feedbackLoadProvider), FeedbackLoadStatus.failed);

    await container
        .read(feedbackAutoSaveProvider.notifier)
        .flushPendingSave(force: true);

    expect(puts, isEmpty);
    expect(container.read(feedbackSaveStatusProvider), FeedbackSaveStatus.idle);
  });

  group('saveSnackBarMessage', () {
    test('is the base text when nothing is skipped', () {
      expect(saveSnackBarMessage('Saving...', const []), 'Saving...');
    });

    test('names every skipped file', () {
      expect(
        saveSnackBarMessage(
            'Saving...', const ['game_config.json', 'feedback.json']),
        'Saving... Skipped game_config.json and feedback.json: not loaded '
        'from the server (reload or import them first).',
      );
    });
  });

  group('ContentNotifier.mergeIdCounters', () {
    test('raises lower fields and keeps higher local ones', () {
      final notifier = ContentNotifier();
      notifier.mergeIdCounters(
          const IdCounters(series: 9, book: 1, level: 50, question: 4));
      notifier.mergeIdCounters(
          const IdCounters(series: 4, book: 3, level: 20, question: 189));

      expect(notifier.state.idCounters,
          const IdCounters(series: 9, book: 3, level: 50, question: 189));
    });
  });
}
