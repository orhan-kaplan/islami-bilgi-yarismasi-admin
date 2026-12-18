/// Asset server'ın adresi ve URL kurma yardımcıları.
///
/// Bu adres daha önce 16 dosyada string olarak tekrarlanıyordu; port çakışması
/// veya adres değişikliği her birine ayrı dokunmayı gerektiriyordu. Tüm URL
/// kurulumu buradan geçer.
///
/// Server'ı farklı bir portta çalıştırmak için build sırasında:
/// ```
/// flutter run -d chrome --dart-define=ASSET_SERVER_URL=http://localhost:9090
/// ```
class AssetServerConfig {
  const AssetServerConfig._();

  /// Server'ın kök adresi. Sondaki `/` içermez.
  static const String baseUrl = String.fromEnvironment(
    'ASSET_SERVER_URL',
    defaultValue: 'http://localhost:8080',
  );

  /// `GET /api/health` — bağlantı kontrolü.
  static String get healthUrl => '$baseUrl/api/health';

  /// `GET/POST /api/preview` — cihaz önizleme kanalı.
  static String get previewUrl => '$baseUrl/api/preview';

  /// `POST /api/sync-pubspec` — mobil uygulamanın pubspec.yaml'ını günceller.
  static String get syncPubspecUrl => '$baseUrl/api/sync-pubspec';

  static String _encodePathSegments(String path) {
    final normalized = path.startsWith('/') ? path.substring(1) : path;
    if (normalized.isEmpty) return '';
    return normalized.split('/').map(Uri.encodeComponent).join('/');
  }

  /// Builds a file URL relative to the assets root with percent-encoded path segments.
  static String fileUrl(String path, {Object? cacheBuster}) {
    final encoded = _encodePathSegments(path);
    final url = '$baseUrl/api/files/$encoded';
    return cacheBuster == null ? url : '$url?t=$cacheBuster';
  }

  /// Builds a directory listing URL (`GET /api/list/<path>`) with percent-encoded segments.
  static String listUrl(String path) {
    final encoded = _encodePathSegments(path);
    return '$baseUrl/api/list/$encoded';
  }

  /// Şu anki zaman damgasından bir cache-buster üretir.
  static int get now => DateTime.now().millisecondsSinceEpoch;
}
