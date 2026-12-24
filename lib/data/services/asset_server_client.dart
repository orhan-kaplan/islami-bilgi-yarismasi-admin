import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import '../../core/constants/asset_server_config.dart';

/// Exception thrown when the Asset Server returns a non-2xx response.
class AssetServerException implements Exception {
  final int statusCode;
  final String message;

  AssetServerException(this.statusCode, this.message);

  @override
  String toString() => 'AssetServerException($statusCode): $message';
}

/// Response from the `/api/health` endpoint.
class HealthResponse {
  final String status;
  final String assetsRoot;
  final bool readWrite;

  HealthResponse({
    required this.status,
    required this.assetsRoot,
    required this.readWrite,
  });

  factory HealthResponse.fromJson(Map<String, dynamic> json) {
    return HealthResponse(
      status: json['status'] as String,
      assetsRoot: json['assetsRoot'] as String,
      readWrite: json['readWrite'] as bool,
    );
  }
}

/// A single entry in a directory listing from `/api/list/{path}`.
class FileEntry {
  final String name;
  final String path;
  final int size;
  final String type;
  final DateTime? modified;

  FileEntry({
    required this.name,
    required this.path,
    required this.size,
    required this.type,
    this.modified,
  });

  factory FileEntry.fromJson(Map<String, dynamic> json) {
    return FileEntry(
      name: json['name'] as String,
      path: json['path'] as String,
      size: json['size'] as int,
      type: json['type'] as String,
      modified: json['modified'] != null
          ? DateTime.tryParse(json['modified'] as String)
          : null,
    );
  }
}

/// A line of the app's own code that uses an asset (see
/// [AssetServerClient.findCodeReferences]).
class CodeReference {
  /// Path relative to the app's project root, e.g. `lib/core/x.dart`.
  final String file;
  final int line;

  const CodeReference({required this.file, required this.line});

  factory CodeReference.fromJson(Map<String, dynamic> json) => CodeReference(
        file: json['file'] as String,
        line: json['line'] as int,
      );

  @override
  String toString() => '$file:$line';
}

/// HTTP client for communicating with the Asset Server.
///
/// All paths passed to methods are in API_Path format (relative to assets root,
/// no `assets/` prefix). Throws [AssetServerException] on non-2xx responses.
class AssetServerClient {
  final String baseUrl;
  final http.Client _client;

  static const Duration _healthTimeout = Duration(seconds: 5);
  static const Duration _fileTimeout = Duration(seconds: 30);

  AssetServerClient({
    this.baseUrl = AssetServerConfig.baseUrl,
    http.Client? client,
  }) : _client = client ?? http.Client();

  /// Check server health.
  ///
  /// Uses a 5-second timeout. Throws [AssetServerException] on non-2xx
  /// or rethrows timeout/network errors.
  Future<HealthResponse> health() async {
    final uri = Uri.parse('$baseUrl/api/health');
    final response = await _client.get(uri).timeout(_healthTimeout);
    _throwIfNotOk(response);
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return HealthResponse.fromJson(json);
  }

  /// Read a file as raw bytes.
  Future<Uint8List> getFile(String apiPath) async {
    final uri = _uri('files', apiPath);
    final response = await _client.get(uri).timeout(_fileTimeout);
    _throwIfNotOk(response);
    return response.bodyBytes;
  }

  /// Read a file as a UTF-8 string.
  Future<String> getFileAsString(String apiPath) async {
    final uri = _uri('files', apiPath);
    final response = await _client.get(uri).timeout(_fileTimeout);
    _throwIfNotOk(response);
    return response.body;
  }

  /// Read a file as a UTF-8 string together with its ETag (`null` when the
  /// server sent none).
  ///
  /// Pass the ETag back as `ifMatch` to [putFile]/[deleteFile] to make the
  /// write conditional: the server answers 412 when the file changed since.
  Future<({String body, String? etag})> getFileWithEtag(String apiPath) async {
    final uri = _uri('files', apiPath);
    final response = await _client.get(uri).timeout(_fileTimeout);
    _throwIfNotOk(response);
    return (body: response.body, etag: response.headers['etag']);
  }

  /// List directory contents.
  Future<List<FileEntry>> listDirectory(String apiPath) async {
    final uri = _uri('list', apiPath);
    final response = await _client.get(uri).timeout(_fileTimeout);
    _throwIfNotOk(response);
    final list = jsonDecode(response.body) as List<dynamic>;
    return list
        .map((e) => FileEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Names of the content files (`data/content/*.json`), in server order. A
  /// missing directory, which the server answers with 404, holds none.
  Future<List<String>> listContentFiles() async {
    try {
      return [
        for (final entry in await listDirectory('data/content'))
          if (entry.type == 'file' && entry.name.endsWith('.json')) entry.name,
      ];
    } on AssetServerException catch (e) {
      if (e.statusCode != 404) rethrow;
      return const [];
    }
  }

  /// Write or overwrite a file at the given path; returns the new ETag when
  /// the server sent one.
  ///
  /// With [ifMatch] the write only happens while the file still has that
  /// ETag; otherwise the server answers 412 ([AssetServerException]) and
  /// leaves the file alone. Without it the write is unconditional.
  Future<String?> putFile(
    String apiPath,
    Uint8List bytes, {
    String? ifMatch,
  }) async {
    final uri = _uri('files', apiPath);
    final response = await _client
        .put(uri, body: bytes, headers: {
          ..._binaryHeaders,
          'If-Match': ?ifMatch,
        })
        .timeout(_fileTimeout);
    _throwIfNotOk(response);
    return response.headers['etag'];
  }

  /// Create a new file at the given path and return its ETag when the server
  /// sent one. Fails with 409 if it already exists.
  Future<String?> createFile(String apiPath, Uint8List bytes) async {
    final uri = _uri('files', apiPath);
    final response = await _client
        .post(uri, body: bytes, headers: _binaryHeaders)
        .timeout(_fileTimeout);
    _throwIfNotOk(response);
    return response.headers['etag'];
  }

  /// Delete a file at the given path; [ifMatch] makes it conditional like
  /// [putFile].
  Future<void> deleteFile(String apiPath, {String? ifMatch}) async {
    final uri = _uri('files', apiPath);
    final response = await _client
        .delete(uri, headers: {'If-Match': ?ifMatch})
        .timeout(_fileTimeout);
    _throwIfNotOk(response);
  }

  /// Create a directory at the given path.
  Future<void> createFolder(String apiPath) async {
    final uri = _uri('folders', apiPath);
    final response = await _client.post(uri).timeout(_fileTimeout);
    _throwIfNotOk(response);
  }

  /// Lines of the app's code (`lib/**/*.dart`, `pubspec.yaml`) that use the
  /// asset at [apiPath].
  ///
  /// Icons, sounds and some images are used only from code, which no content
  /// reference check can see; deleting one breaks the app.
  Future<List<CodeReference>> findCodeReferences(String apiPath) async {
    final uri = _uri('code-references', apiPath);
    final response = await _client.get(uri).timeout(_fileTimeout);
    _throwIfNotOk(response);
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return (json['references'] as List<dynamic>)
        .map((e) => CodeReference.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Syncs the main project's pubspec.yaml with the current image directories.
  ///
  /// Scans every folder under `images/` and updates pubspec.yaml's assets
  /// section to include them all. Call this after creating a new image folder.
  /// Returns the folders the server left out because their names cannot be
  /// written into pubspec.yaml.
  /// Throws [AssetServerException] with 409 if pubspec.yaml has no
  /// `- assets/images/` line to insert under; the file is left untouched.
  Future<List<String>> syncPubspec() async {
    final uri = Uri.parse('$baseUrl/api/sync-pubspec');
    final response = await _client.post(uri).timeout(_fileTimeout);
    _throwIfNotOk(response);
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return (json['skipped'] as List<dynamic>? ?? const []).cast<String>();
  }

  /// `$baseUrl/api/<route>/<apiPath>` with every path segment
  /// percent-encoded.
  ///
  /// Interpolating [apiPath] as-is let a file name end the path early: "#"
  /// started a fragment and "?" a query, so "a#1.png" addressed `a` and
  /// "a.png#b.png" silently wrote `a.png`. The server decodes the path before
  /// touching the file system.
  Uri _uri(String route, String apiPath) {
    final encoded = apiPath.split('/').map(Uri.encodeComponent).join('/');
    return Uri.parse('$baseUrl/api/$route/$encoded');
  }

  /// Throws [AssetServerException] if the response status code is not 2xx.
  void _throwIfNotOk(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message;
      try {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        message = json['error'] as String? ?? response.body;
      } catch (_) {
        message = response.body;
      }
      throw AssetServerException(response.statusCode, message);
    }
  }

  static const Map<String, String> _binaryHeaders = {
    'Content-Type': 'application/octet-stream',
  };
}
