import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/content_state.dart';
import '../../data/models/id_counters.dart';
import '../../data/services/asset_server_client.dart';
import '../../data/services/json_parser.dart';
import 'asset_server_providers.dart';
import 'connectivity_providers.dart';
import 'content_providers.dart';
import 'file_versions_provider.dart';
import 'history_providers.dart';
import 'id_counters_sync_providers.dart';

// =============================================================================
// Auto-Load Status
// =============================================================================

/// Status of the auto-load sequence.
enum AutoLoadStatus { idle, loading, loaded, failed }

/// Neden başarısız olduğu — banner aksi halde her hatayı "sunucu kapalı"
/// diye gösterip kullanıcıyı yanlış yere yolluyordu.
///
/// [serverReachable] true ise `/api/health` cevap vermiştir: sorun sunucunun
/// kapalı olması değil, okunan dosyalardan biridir.
class AutoLoadFailure {
  final bool serverReachable;
  final String message;

  const AutoLoadFailure({
    required this.serverReachable,
    required this.message,
  });
}

/// Son auto-load denemesinin hata detayı; başarıda null'a döner.
final autoLoadErrorProvider = StateProvider<AutoLoadFailure?>((ref) => null);

// =============================================================================
// Auto-Load Notifier
// =============================================================================

/// Manages the startup auto-load sequence that fetches all JSON data files
/// from the asset server and populates ContentState.
///
/// The auto-load is triggered when server connectivity becomes [ServerConnectivity.connected]
/// for the first time. It performs the following sequence:
/// 1. Check health
/// 2. List `data/` directory
/// 3. Fetch `data/series.json`, `data/books.json`, `data/rewards.json`, `data/hadiths.json`
/// 4. List `data/content/`
/// 5. Fetch every `.json` file under `data/content/`
/// 6. Parse and populate ContentState
/// 7. Set saved baseline and clear undo/redo history
class AutoLoadNotifier extends StateNotifier<AutoLoadStatus> {
  AutoLoadNotifier(this._ref) : super(AutoLoadStatus.idle) {
    _listenForConnection();
  }

  final Ref _ref;
  bool _hasLoadedOnce = false;
  bool _loadedFromServer = false;

  /// Whether the auto-load has completed successfully at least once.
  bool get hasLoadedOnce => _hasLoadedOnce;

  /// Whether the in-memory session came from GET, not a ZIP / local keep.
  ///
  /// First connect after a ZIP import must not look like a cold start: the
  /// reconnect dialog uses this to offer Save vs Reload.
  bool get loadedFromServer => _loadedFromServer;

  /// Listens for the first time server connectivity becomes connected.
  void _listenForConnection() {
    // Check current state immediately
    final currentConnectivity = _ref.read(serverConnectivityProvider);
    if (currentConnectivity == ServerConnectivity.connected && !_hasLoadedOnce) {
      _performAutoLoad();
      return;
    }

    // Listen for future changes
    _ref.listen<ServerConnectivity>(
      serverConnectivityProvider,
      (previous, next) {
        if (next == ServerConnectivity.connected && !_hasLoadedOnce) {
          _performAutoLoad();
        }
      },
    );
  }

  /// Performs the full auto-load sequence.
  ///
  /// [force] is for Retry / "Reload from Server". Without it, an in-memory
  /// ZIP or locally created tree is left alone so the first `connected`
  /// transition cannot wipe the fallback session.
  Future<void> performAutoLoad({bool force = false}) async {
    await _performAutoLoad(force: force);
  }

  /// Marks the session as loaded without fetching (ZIP import / keep-local).
  ///
  /// Enables auto-save and hides the failed banner. Does not claim the
  /// bytes on disk match memory — [loadedFromServer] stays false.
  void markSessionLoaded() {
    _hasLoadedOnce = true;
    if (mounted) {
      state = AutoLoadStatus.loaded;
    }
  }

  /// After a successful flush of local work onto the server.
  void markSyncedToServer() {
    _hasLoadedOnce = true;
    _loadedFromServer = true;
    if (mounted && state != AutoLoadStatus.loading) {
      state = AutoLoadStatus.loaded;
    }
  }

  Future<void> _performAutoLoad({bool force = false}) async {
    if (state == AutoLoadStatus.loading) return;

    if (!force && _ref.read(contentStateProvider).hasAnyContent) {
      _hasLoadedOnce = true;
      if (mounted) {
        state = AutoLoadStatus.loaded;
      }
      return;
    }

    state = AutoLoadStatus.loading;

    // Health'i geçtiysek sunucu ayaktadır; banner'ın doğru şeyi söylemesi
    // buna bakıyor.
    var serverReachable = false;

    try {
      if (force) await _ref.read(fileVersionsProvider).drain();
      if (!mounted) return;
      final client = _ref.read(assetServerClientProvider);
      final parser = JsonParser();

      // 1. Check health
      await client.health();
      serverReachable = true;

      // 2. Fetch core data files, optional id_counters, and content directory listing in parallel.
      Future<IdCounters> loadIdCounters() async {
        try {
          return parser.parseIdCounters(
            await client.getFileAsString('data/id_counters.json'),
          );
        } on AssetServerException catch (e) {
          if (e.statusCode != 404) rethrow;
          return IdCounters.zero;
        }
      }

      final versions = <String, String?>{};
      Future<String> readDocument(String path) async {
        final file = await client.getFileWithEtag(path);
        versions[path] = file.etag;
        return file.body;
      }

      final coreResults = await Future.wait<Object>([
        readDocument('data/series.json'),
        readDocument('data/books.json'),
        readDocument('data/rewards.json'),
        readDocument('data/hadiths.json'),
        loadIdCounters(),
        client.listDirectory('data/content'),
      ]);

      final series = parser.parseSeries(coreResults[0] as String);
      final books = parser.parseBooks(coreResults[1] as String);
      final rewards = parser.parseRewards(coreResults[2] as String);
      final hadiths = parser.parseHadiths(coreResults[3] as String);
      final idCounters = coreResults[4] as IdCounters;
      final contentEntries = coreResults[5] as List<FileEntry>;

      // 3. Fetch all content files in parallel while preserving directory order.
      final jsonEntries = contentEntries
          .where((e) => e.type == 'file' && e.name.endsWith('.json'))
          .toList();
      final parsedEntries = await Future.wait(
        jsonEntries.map((entry) async {
          final contentJson =
              await readDocument('data/content/${entry.name}');
          return MapEntry(entry.name, parser.parseContentFile(contentJson));
        }),
      );
      final contentFiles = <String, dynamic>{
        for (final entry in parsedEntries) entry.key: entry.value,
      };

      // 5. Construct ContentState
      final loadedState = ContentState(
        series: series,
        books: books,
        contentFiles: Map.from(contentFiles),
        rewards: rewards,
        hadiths: hadiths,
        idCounters: idCounters,
      );

      // Reserve the entire legacy range before publishing any questions.
      // Keep the unnumbered files as the baseline for the first auto-save.
      final content = _ref.read(contentStateProvider.notifier);
      final missing = ContentNotifier.missingQuestionIdCount(loadedState);
      int? first;
      if (missing > 0) {
        content.mergeIdCounters(idCounters.atLeast(loadedState.usedIds));
        first = await _ref.read(serverIdCountersSyncProvider)
            .reserveIds(IdKind.question, count: missing);
      }
      if (!mounted) return;
      _ref.read(fileVersionsProvider).replaceCatalog(versions);
      content.importContent(loadedState, firstNewQuestionId: first);
      content.forgetLocalIds();

      // 7. Set saved baseline
      _ref.read(savedBaselineProvider.notifier).state = loadedState;

      // 8. Clear undo/redo history
      _ref.read(historyProvider.notifier).clear();

      _hasLoadedOnce = true;
      _loadedFromServer = true;
      _ref.read(autoLoadErrorProvider.notifier).state = null;

      if (mounted) {
        state = AutoLoadStatus.loaded;
      }
    } catch (e) {
      // Hatayı yutmak, bozuk bir içerik dosyasını da "sunucu kapalı" gibi
      // gösteriyordu; detayı sakla ki banner doğru şeyi söylesin.
      _ref.read(autoLoadErrorProvider.notifier).state = AutoLoadFailure(
        serverReachable: serverReachable,
        message: e.toString(),
      );
      if (mounted) {
        state = AutoLoadStatus.failed;
      }
    }
  }
}

// =============================================================================
// Providers
// =============================================================================

/// Provider for the auto-load notifier that manages startup data loading.
final autoLoadProvider =
    StateNotifierProvider<AutoLoadNotifier, AutoLoadStatus>(
  (ref) => AutoLoadNotifier(ref),
);

/// Convenience provider exposing just the auto-load status.
final autoLoadStatusProvider = Provider<AutoLoadStatus>((ref) {
  return ref.watch(autoLoadProvider);
});

/// Whether auto-load has completed successfully (used to gate auto-save).
final autoLoadCompleteProvider = Provider<bool>((ref) {
  return ref.watch(autoLoadProvider) == AutoLoadStatus.loaded;
});
