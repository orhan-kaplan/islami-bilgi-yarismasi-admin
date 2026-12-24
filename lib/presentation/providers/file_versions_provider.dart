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

  /// Files the author agreed to replace although this tab never read them,
  /// with the version they agreed to (`null` for an import: any version).
  final _replaceable = <String, String?>{};

  /// Paths thought to be free where a create found a file.
  final _taken = <String>{};
  bool _catalogLoaded = false;

  bool tracked(String path) => _tags.containsKey(path) || _absent(path);

  bool _absent(String path) =>
      _missing.contains(path) ||
      (_catalogLoaded &&
          path.startsWith('data/content/') &&
          !_tags.containsKey(path));

  /// Whether the server may hold a file at [path] that this tab never read
  /// and the author did not agree to replace.
  bool mayHideUnread(String path) =>
      !_tags.containsKey(path) &&
      !_replaceable.containsKey(path) &&
      (_taken.contains(path) || !_absent(path));

  void allowReplace(String path, [String? etag]) => _replaceable[path] = etag;

  void loaded(String path, String? etag) {
    _missing.remove(path);
    _taken.remove(path);
    _replaceable.remove(path);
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
    _taken.removeWhere((path) => path.startsWith('data/content/'));
    _replaceable.removeWhere((path, _) => path.startsWith('data/content/'));
    versions.forEach(loaded);
    _catalogLoaded = true;
  }

  String? _precondition(String path) {
    if (!_tags.containsKey(path)) return _replaceable[path];
    final tag = _tags[path];
    // Once a file has been read, losing its version must never downgrade to
    // a blind PUT.
    if (tag == null || tag.isEmpty) {
      throw AssetServerException(
        428,
        'Missing file version. Reload from a server that exposes ETag.',
      );
    }
    return tag;
  }

  /// Writes [path] without ever replacing a file blindly: a PUT carries the
  /// version this tab read or the author agreed to replace, anything else is
  /// a create. Only a confirmed import replaces a file unconditionally.
  Future<void> write(
    AssetServerClient client,
    String path,
    Uint8List bytes,
  ) async {
    final replace = _tags.containsKey(path) ||
        (_replaceable.containsKey(path) &&
            (_taken.contains(path) || !_absent(path)));
    try {
      final etag = replace
          ? await client.putFile(path, bytes, ifMatch: _precondition(path))
          : await client.createFile(path, bytes);
      if (etag != null || !replace || tracked(path)) loaded(path, etag);
    } on AssetServerException catch (e) {
      // The version the author agreed to replace is gone: ask again.
      if (e.statusCode == 412) _replaceable.remove(path);
      if (replace || e.statusCode != 409) rethrow;
      _taken.add(path);
      // An import agreed to a free path, not to this file.
      _replaceable.remove(path);
      throw AssetServerException(
        409,
        'The server already has this file and this tab never loaded it. '
        'Save manually to choose which version to keep.',
      );
    }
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
