import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';

import '../../helpers/fake_asset_server.dart';

const firstContent = 'data/content/book_1.json';
const catalog = 'data/books.json';

/// Each tab gets its own client and providers, sharing only the server files.
class SaveConflictServer extends FakeAssetServer {
  SaveConflictServer() {
    const initial = {
      'data/series.json':
          '[{"id":1,"name":"Series","sort_order":1,"is_locked":false,"icon_emoji":"A"}]',
      catalog:
          '[{"id":1,"title":"Book","description":"D","asset_image":"assets/images/book_1/cover.webp","book_order":1,"series_id":1,"content_file":"book_1.json"}]',
      firstContent:
          '{"levels":[{"id":1,"book_id":1,"category_name":"C","level_order":1,"title":"Original","unlock_score":0,"questions":[]}]}',
      'data/rewards.json': '[]',
      'data/hadiths.json': '[]',
      'data/id_counters.json':
          '{"last_series_id":1,"last_book_id":1,"last_level_id":1,"last_question_id":0}',
    };
    initial.forEach(seed);
    intercept = (request) async {
      if (request.method == 'GET') return null;
      final path = request.url.path.replaceFirst('/api/files/', '');
      attempts.add(path);
      final status = await beforeWrite?.call(path);
      if (status != null && status >= 400) {
        return http.Response('{"error":"write failed"}', status);
      }
      return null;
    };
  }

  final attempts = <String>[];
  Future<int> Function(String path)? beforeWrite;

  Future<ProviderContainer> openTab() async {
    final tab = ProviderContainer(
      overrides: [
        assetServerClientProvider.overrideWithValue(
          AssetServerClient(client: client),
        ),
      ],
    );
    addTearDown(tab.dispose);
    tab.read(autoSaveControllerProvider);
    await tab.read(autoLoadProvider.notifier).performAutoLoad();
    expect(
      tab.read(autoLoadProvider),
      AutoLoadStatus.loaded,
      reason: tab.read(autoLoadErrorProvider)?.message,
    );
    return tab;
  }
}

void renameFirstLevel(ProviderContainer tab, String title) {
  const name = 'book_1.json';
  final level = tab.read(contentStateProvider).contentFiles[name]!.single;
  tab
      .read(contentStateProvider.notifier)
      .updateLevel(name, level.copyWith(title: title));
}

void addSecondBook(ProviderContainer tab, {String title = 'New book'}) {
  final first = tab.read(contentStateProvider).books.single;
  tab
      .read(contentStateProvider.notifier)
      .addBook(
        first.copyWith(
          id: 2,
          bookOrder: 2,
          title: title,
          contentFile: 'book_2.json',
        ),
      );
}
