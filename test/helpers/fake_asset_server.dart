import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// In-memory stand-in for the asset server's `/api/files`, `/api/list` and
/// `/api/health` endpoints with the ETag / If-Match semantics of the real one:
///
/// * GET returns the body and a strong ETag (404 when absent),
/// * PUT / DELETE honour `If-Match` (412 on mismatch or absent file),
/// * POST creates and answers 409 when the file exists,
/// * `/api/list/<dir>` lists the files directly inside `<dir>` (404 when
///   there are none: only files are stored, so the directory is missing).
///
/// Several tabs share one instance, which is what makes races observable.
class FakeAssetServer {
  /// Files by API path (without `/api/files/`).
  final Map<String, String> files = {};
  final Map<String, int> _versions = {};

  /// Every request as `METHOD path-after-/api/files/` (list calls included
  /// as `LIST dir`).
  final List<String> log = [];

  /// Bodies written per path, in order (PUT and POST).
  final Map<String, List<String>> writes = {};

  /// Runs before the built-in handling; return a response to short-circuit.
  Future<http.Response?> Function(http.Request request)? intercept;

  late final MockClient client = MockClient(_handle);

  String etagOf(String path) => '"v${_versions[path]}"';

  void seed(String path, String body) {
    files[path] = body;
    _versions[path] = (_versions[path] ?? 0) + 1;
  }

  Map<String, dynamic> json(String path) =>
      jsonDecode(files[path]!) as Map<String, dynamic>;

  Future<http.Response> _handle(http.Request r) async {
    final hook = intercept;
    if (hook != null) {
      final early = await hook(r);
      if (early != null) return early;
    }
    final path = r.url.path;
    if (path == '/api/health') {
      return http.Response(
          '{"status":"ok","assetsRoot":"/x","readWrite":true}', 200);
    }
    if (path.startsWith('/api/list/')) {
      final dir = Uri.decodeFull(path.substring('/api/list/'.length));
      log.add('LIST $dir');
      final entries = [
        for (final p in files.keys)
          if (p.startsWith('$dir/') && !p.substring(dir.length + 1).contains('/'))
            {
              'name': p.split('/').last,
              'path': p,
              'size': files[p]!.length,
              'type': 'file',
            },
      ];
      if (entries.isEmpty) {
        return http.Response('{"error":"Directory not found: $dir"}', 404);
      }
      return http.Response(jsonEncode(entries), 200);
    }
    if (!path.startsWith('/api/files/')) {
      return http.Response('{"error":"nf"}', 404);
    }
    final file = Uri.decodeFull(path.substring('/api/files/'.length));
    log.add('${r.method} $file');
    final exists = files.containsKey(file);
    final ifMatch = r.headers['if-match'];
    bool precondition() => ifMatch == null || (exists && ifMatch == etagOf(file));

    switch (r.method) {
      case 'GET':
        if (!exists) return http.Response('{"error":"not found"}', 404);
        return http.Response(files[file]!, 200,
            headers: {'etag': etagOf(file)});
      case 'PUT':
        if (!precondition()) return http.Response('{"error":"stale"}', 412);
        _store(file, r);
        return http.Response('{"success":true}', 200,
            headers: {'etag': etagOf(file)});
      case 'POST':
        if (exists) return http.Response('{"error":"exists"}', 409);
        _store(file, r);
        return http.Response('{"success":true}', 201,
            headers: {'etag': etagOf(file)});
      case 'DELETE':
        if (!exists) return http.Response('{"error":"not found"}', 404);
        if (!precondition()) return http.Response('{"error":"stale"}', 412);
        files.remove(file);
        return http.Response('{"success":true}', 200);
    }
    return http.Response('{"error":"nf"}', 405);
  }

  void _store(String file, http.Request r) {
    final body = utf8.decode(r.bodyBytes, allowMalformed: true);
    seed(file, body);
    (writes[file] ??= []).add(body);
  }
}
