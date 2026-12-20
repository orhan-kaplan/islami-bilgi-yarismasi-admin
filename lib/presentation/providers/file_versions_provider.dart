import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/asset_server_client.dart';

/// Versions belong to the bytes loaded by this tab. A rejected write must
/// never adopt a newer ETag without loading the matching document.
final fileVersionsProvider = Provider((ref) => FileVersions());

class FileVersions {
  // Reload must read after outstanding requests have updated their versions
  // and queues. The loading state prevents new saves on that channel.
  final _writes = <Future<bool>>{};

  Future<bool> track(Future<bool> write) {
    _writes.add(write);
    return write.whenComplete(() => _writes.remove(write));
  }

  Future<void> drain() async {
    await Future.wait(_writes.toList());
  }

  final _tags = <String, String?>{};
  final _missing = <String>{};
  bool _catalogLoaded = false;

  bool tracked(String path) => _tags.containsKey(path) || _absent(path);

  bool _absent(String path) =>
      _missing.contains(path) ||
      (_catalogLoaded &&
          path.startsWith('data/content/') &&
          !_tags.containsKey(path));

  void loaded(String path, String? etag) {
    _missing.remove(path);
    _tags[path] = etag;
  }

  void missing(String path) {
    _tags.remove(path);
    _missing.add(path);
  }

  /// Replace the directory snapshot only after the entire load succeeded.
  void replaceCatalog(Map<String, String?> versions) {
    _tags.removeWhere((path, _) => path.startsWith('data/content/'));
    _missing.removeWhere((path) => path.startsWith('data/content/'));
    versions.forEach(loaded);
    _catalogLoaded = true;
  }

  String? _precondition(String path) {
    final tag = _tags[path];
    // An explicit local import may have no server snapshot. Once a file
    // has been read, losing its version must never downgrade to a blind PUT.
    if (_tags.containsKey(path) && (tag == null || tag.isEmpty)) {
      throw AssetServerException(
        428,
        'Missing file version. Reload from a server that exposes ETag.',
      );
    }
    return tag;
  }

  Future<void> write(
    AssetServerClient client,
    String path,
    Uint8List bytes,
  ) async {
    final create = _absent(path);
    final etag = create
        ? await client.createFile(path, bytes)
        : await client.putFile(path, bytes, ifMatch: _precondition(path));
    if (etag != null || tracked(path)) loaded(path, etag);
  }

  Future<void> delete(AssetServerClient client, String path) async {
    // Removing a never-published draft must not delete another tab's file.
    if (_absent(path)) return;
    try {
      await client.deleteFile(path, ifMatch: _precondition(path));
    } on AssetServerException catch (e) {
      if (e.statusCode != 404) rethrow;
    }
    missing(path);
  }
}
