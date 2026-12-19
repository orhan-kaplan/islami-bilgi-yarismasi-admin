// assetListProvider pulls in the web-only audio player (dart:js_interop), so
// this runs with `flutter test --platform chrome`.
@TestOn('chrome')
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/validation_providers.dart';

// A7: the asset tabs signal an upload/delete by invalidating
// [assetListProvider]. The "Asset not found" warnings were only recomputed on
// content edits, so they stayed stale after uploading the missing file.

void main() {
  const book = BookModel(
    id: 1,
    title: 'Book 1',
    description: 'Desc',
    assetImage: 'assets/images/book_1/cover.webp',
    bookOrder: 1,
    seriesId: 1,
    contentFile: 'book_1.json',
  );

  Future<ProviderContainer> setUpContainer(
      bool Function() coverExists) async {
    final mock = MockClient((r) async {
      if (r.url.path == '/api/list/images/book_1') {
        final entries = coverExists()
            ? [
                {
                  'name': 'cover.webp',
                  'path': 'images/book_1/cover.webp',
                  'size': 1,
                  'type': 'file',
                }
              ]
            : <Map<String, Object>>[];
        return http.Response(jsonEncode(entries), 200);
      }
      return http.Response('{"error":"nf"}', 404);
    });
    final container = ProviderContainer(overrides: [
      assetServerClientProvider
          .overrideWithValue(AssetServerClient(client: mock)),
      isServerConnectedProvider.overrideWithValue(true),
      contentStateProvider.overrideWith((ref) => ContentNotifier(
            const ContentState(
              series: [],
              books: [book],
              contentFiles: {},
              rewards: [],
              hadiths: [],
            ),
          )),
    ]);
    addTearDown(container.dispose);
    container.listen(missingAssetValidationProvider, (_, _) {});
    return container;
  }

  test('uploading the missing file clears its "Asset not found" warning',
      () async {
    var exists = false;
    final container = await setUpContainer(() => exists);

    final before =
        await container.read(missingAssetValidationProvider.future);
    expect(before.map((i) => i.message),
        contains(contains('images/book_1/cover.webp')));

    exists = true;
    container.invalidate(assetListProvider); // what the asset tabs do
    await pumpEventQueue();

    final after = await container.read(missingAssetValidationProvider.future);
    expect(after, isEmpty);
  });

  test('deleting a referenced file adds the warning without a content edit',
      () async {
    var exists = true;
    final container = await setUpContainer(() => exists);

    expect(await container.read(missingAssetValidationProvider.future),
        isEmpty);

    exists = false;
    container.invalidate(assetListProvider);
    await pumpEventQueue();

    final after = await container.read(missingAssetValidationProvider.future);
    expect(after.map((i) => i.message),
        contains(contains('images/book_1/cover.webp')));
  });
}
