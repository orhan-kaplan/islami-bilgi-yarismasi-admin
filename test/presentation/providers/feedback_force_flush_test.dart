import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_content_providers.dart';

class _ConnectedConnectivity extends ServerConnectivityNotifier {
  _ConnectedConnectivity(super.ref) {
    state = ServerConnectivity.connected;
  }
}

const _feedbackPath = '/api/files/data/feedback.json';

void main() {
  late List<http.Request> puts;

  ProviderContainer createContainer(
      Future<http.Response> Function(http.Request) onFeedbackGet) {
    final mock = MockClient((r) async {
      if (r.url.path == '/api/health') {
        return http.Response(
            '{"status":"ok","assetsRoot":"/x","readWrite":true}', 200);
      }
      if (r.method == 'GET' && r.url.path == _feedbackPath) {
        return onFeedbackGet(r);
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

  List<http.Request> feedbackPuts() =>
      puts.where((r) => r.url.path == _feedbackPath).toList();

  setUp(() => puts = []);

  group('force flush of feedback.json', () {
    test('does not PUT an empty document when the stored file is malformed',
        () async {
      final container =
          createContainer((_) async => http.Response('{"quiz": [,}', 200));
      container.read(feedbackAutoSaveProvider);
      await pumpEventQueue();
      expect(container.read(feedbackLoadProvider), FeedbackLoadStatus.failed);

      await container
          .read(feedbackAutoSaveProvider.notifier)
          .flushPendingSave(force: true);

      expect(feedbackPuts(), isEmpty);
    });

    test('does not PUT an empty document while the initial load is in flight',
        () async {
      final pendingGet = Completer<http.Response>();
      final container = createContainer((_) => pendingGet.future);
      container.read(feedbackAutoSaveProvider);
      await pumpEventQueue();
      expect(container.read(feedbackLoadProvider), FeedbackLoadStatus.loading);

      await container
          .read(feedbackAutoSaveProvider.notifier)
          .flushPendingSave(force: true);

      expect(feedbackPuts(), isEmpty);
      pendingGet.complete(http.Response('{}', 404));
      await pumpEventQueue();
    });
  });
}
