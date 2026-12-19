import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_providers.dart';

// A11: every reload (load status leaving and re-entering "loaded") used to add
// another set of listeners to the content providers.

class _Load extends AutoLoadNotifier {
  _Load(super.ref);
  void set(AutoLoadStatus s) => state = s;
}

class _FbLoad extends FeedbackLoadNotifier {
  _FbLoad(super.ref);
  void set(FeedbackLoadStatus s) => state = s;
}

class _GcLoad extends GameConfigLoadNotifier {
  _GcLoad(super.ref);
  void set(GameConfigLoadStatus s) => state = s;
}

void main() {
  test('reloading content does not stack listeners on the content providers',
      () async {
    var contentListeners = 0;
    var feedbackListeners = 0;
    var gameConfigListeners = 0;

    final container = ProviderContainer(overrides: [
      assetServerClientProvider.overrideWithValue(AssetServerClient(
          client: MockClient((_) async => throw http.ClientException('off')))),
      isServerConnectedProvider.overrideWithValue(false),
      autoLoadProvider.overrideWith((ref) => _Load(ref)),
      feedbackLoadProvider.overrideWith((ref) => _FbLoad(ref)),
      gameConfigLoadProvider.overrideWith((ref) => _GcLoad(ref)),
      contentStateProvider.overrideWith((ref) {
        ref.onAddListener(() => contentListeners++);
        return ContentNotifier();
      }),
      feedbackContentProvider.overrideWith((ref) {
        ref.onAddListener(() => feedbackListeners++);
        return FeedbackContentNotifier();
      }),
      gameConfigProvider.overrideWith((ref) {
        ref.onAddListener(() => gameConfigListeners++);
        return GameConfigNotifier();
      }),
    ]);
    addTearDown(container.dispose);

    final load = container.read(autoLoadProvider.notifier) as _Load;
    final fb = container.read(feedbackLoadProvider.notifier) as _FbLoad;
    final gc = container.read(gameConfigLoadProvider.notifier) as _GcLoad;
    container.read(autoSaveControllerProvider);
    container.read(feedbackAutoSaveProvider);
    container.read(gameConfigAutoSaveProvider);

    void loadAll() {
      load.set(AutoLoadStatus.loaded);
      fb.set(FeedbackLoadStatus.loaded);
      gc.set(GameConfigLoadStatus.loaded);
    }

    void unloadAll() {
      load.set(AutoLoadStatus.loading);
      fb.set(FeedbackLoadStatus.loading);
      gc.set(GameConfigLoadStatus.loading);
    }

    loadAll();
    await pumpEventQueue();
    final afterFirst = [
      contentListeners,
      feedbackListeners,
      gameConfigListeners,
    ];

    for (var i = 0; i < 3; i++) {
      unloadAll();
      await pumpEventQueue();
      loadAll();
      await pumpEventQueue();
    }

    expect(contentListeners, afterFirst[0],
        reason: 'contentStateProvider listeners added by reloads');
    expect(feedbackListeners, afterFirst[1],
        reason: 'feedbackContentProvider listeners added by reloads');
    expect(gameConfigListeners, afterFirst[2],
        reason: 'gameConfigProvider listeners added by reloads');
  });
}
