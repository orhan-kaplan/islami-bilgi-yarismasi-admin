import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/asset_server_client.dart';
import 'asset_server_providers.dart';

/// Provider that lists directory contents from the asset server.
///
/// Takes an API_Path (e.g., 'images', 'audio') and returns the list of
/// [FileEntry] items in that directory.
///
/// The asset tabs invalidate it after every upload, rename and delete; the
/// missing-asset validation lists through it too, so its warnings follow
/// those changes without a content edit. Kept free of web-only imports so
/// the validation providers stay usable outside the browser.
final assetListProvider =
    FutureProvider.family<List<FileEntry>, String>((ref, path) async {
  final client = ref.watch(assetServerClientProvider);
  return client.listDirectory(path);
});
