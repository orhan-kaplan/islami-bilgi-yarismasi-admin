import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/content_state.dart';
import '../../data/services/asset_server_client.dart';
import '../../data/services/content_file_mapping.dart';
import '../../data/services/json_serializer.dart';
import '../../data/services/save_gating.dart';
import 'asset_server_providers.dart';
import 'auto_load_providers.dart';
import 'connectivity_providers.dart';
import 'content_providers.dart';
import 'feedback_auto_save_providers.dart';
import 'feedback_content_providers.dart';
import 'game_config_auto_save_providers.dart';
import 'game_config_providers.dart';
import 'history_providers.dart';
import 'validation_providers.dart';

// =============================================================================
// Save Status
// =============================================================================

/// Status of the auto-save system.
enum SaveStatus { idle, saving, saved, error }

// =============================================================================
// AutoSaveController
// =============================================================================

/// Lifecycle-aware controller that manages debounced auto-save.
///
/// Listens to [contentStateProvider] changes, diffs against previous state to
/// determine affected files, debounces per-file (2s), then serializes and saves
/// each changed file to the asset server.
///
/// The controller:
/// 1. Only starts listening AFTER [autoLoadCompleteProvider] is true
/// 2. Only saves when [isServerConnectedProvider] is true
/// 3. On content change: determines which files changed using [getChangedFiles]
/// 4. For each changed file: starts/resets a 2-second debounce timer
/// 5. When timer fires: serializes the relevant data and PUTs to server
/// 6. Tracks save status: idle → saving → saved (or error)
/// 7. [flushPendingSaves]: cancels all timers and immediately saves all pending
/// 8. On successful save: merges that file's slice into [savedBaselineProvider]
class AutoSaveController extends StateNotifier<SaveStatus> {
  AutoSaveController(this._ref) : super(SaveStatus.idle) {
    _init();
  }

  final Ref _ref;
  final Map<String, Timer> _debounceTimers = {};
  final Set<String> _pendingFiles = {};

  /// Validasyon ya da yazım hatası nedeniyle diske gitmemiş dosyalar.
  ///
  /// [_pendingFiles] debounce bekleyenleri de içerdiği için, "kaydedildi"
  /// durumunu yalnızca bu küme boşken göstermek gerekiyor.
  final Set<String> _blockedFiles = {};
  final JsonSerializer _serializer = JsonSerializer();

  static const Duration _debounceDuration = Duration(seconds: 2);

  /// Initializes the controller by waiting for auto-load to complete,
  /// then starts listening to content state changes.
  void _init() {
    // If auto-load is already complete, start listening immediately
    final autoLoadComplete = _ref.read(autoLoadCompleteProvider);
    if (autoLoadComplete) {
      _startListening();
      return;
    }

    // Otherwise, wait for auto-load to complete
    _ref.listen<bool>(autoLoadCompleteProvider, (previous, next) {
      if (next == true && previous != true) {
        _startListening();
      }
    });
  }

  /// Starts listening to content state changes.
  void _startListening() {
    _ref.listen<ContentState>(contentStateProvider, (previous, next) {
      if (previous == null) return;
      _onContentChanged(previous, next);
    });

    // Anything that already differs from the saved baseline when listening
    // starts never produces a change event. Load-time fixes land here:
    // importContent numbers id-less questions while the baseline keeps the
    // files as read, and those ids must reach disk.
    final baseline = _ref.read(savedBaselineProvider);
    if (baseline != null) {
      _onContentChanged(baseline, _ref.read(contentStateProvider));
    }
  }

  /// Determines which files changed and schedules debounced saves.
  ///
  /// Değişiklikler bağlantı yokken de kuyruğa alınır. Bağlantı kopukken
  /// bunları hiç kaydetmemek, yeniden bağlanınca yapılan flush'ın sessizce
  /// boşa çıkmasına — düzenlemenin yalnızca tarayıcı belleğinde kalmasına —
  /// yol açıyordu. Asıl yazma [_saveFile] içinde yine bağlantıya bakar.
  void _onContentChanged(ContentState previous, ContentState current) {
    final changedFiles = getChangedFiles(previous, current);

    for (final filePath in changedFiles) {
      _pendingFiles.add(filePath);
      // Cancel existing timer for this file and start a new one
      _debounceTimers[filePath]?.cancel();
      _debounceTimers[filePath] = Timer(_debounceDuration, () {
        _saveFile(filePath);
      });
    }
  }

  /// Saves a single file to the server.
  ///
  /// Before saving, checks for ERROR-level validation issues for the target
  /// file. If errors exist, the save is blocked and the file remains pending.
  Future<void> _saveFile(String apiPath) async {
    _debounceTimers.remove(apiPath);

    // Double-check connectivity before saving
    if (!_ref.read(isServerConnectedProvider)) return;

    // Check validation: block save if ERROR-level issues exist for this file
    final validationIssues = _ref.read(validationResultsProvider);
    if (!isSaveAllowedForFile(apiPath, validationIssues)) {
      // Keep the file in pending so it can be retried later
      _pendingFiles.add(apiPath);
      _blockedFiles.add(apiPath);
      if (mounted) {
        state = SaveStatus.error;
      }
      return;
    }

    _pendingFiles.remove(apiPath);
    _blockedFiles.remove(apiPath);

    if (mounted) {
      state = SaveStatus.saving;
    }

    try {
      final client = _ref.read(assetServerClientProvider);
      final contentState = _ref.read(contentStateProvider);

      if (await _writeFile(client, apiPath, contentState)) {
        _mergeSavedFileIntoBaseline(apiPath, contentState);
      }

      if (mounted) {
        // Başka bir dosya hâlâ bloklanmışsa "kaydedildi" demek yanlış olur.
        if (_blockedFiles.isNotEmpty) {
          state = SaveStatus.error;
          return;
        }
        state = SaveStatus.saved;
        // Reset to idle after a brief delay
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted && state == SaveStatus.saved) {
            state = SaveStatus.idle;
          }
        });
      }
    } catch (_) {
      // Keep the file pending so a later flush can retry it. Dropping it here
      // would strand the edit in browser memory with no way to re-save.
      _pendingFiles.add(apiPath);
      _blockedFiles.add(apiPath);
      if (mounted) {
        state = SaveStatus.error;
      }
    }
  }

  /// Writes one file to the server; returns whether it was handled.
  ///
  /// A content file that is no longer in [contentState] belongs to a deleted
  /// book, so it is deleted from the server rather than written — otherwise it
  /// stays on disk, ships inside the app bundle, and reappears on the next
  /// auto-load.
  Future<bool> _writeFile(
    AssetServerClient client,
    String apiPath,
    ContentState contentState,
  ) async {
    final bytes = _serializeForPath(apiPath, contentState);
    if (bytes != null) {
      await client.putFile(apiPath, bytes);
      return true;
    }

    if (_isRemovedContentFile(apiPath, contentState)) {
      try {
        await client.deleteFile(apiPath);
      } on AssetServerException catch (e) {
        // Already absent on the server — that is the state we wanted.
        if (e.statusCode != 404) rethrow;
      }
      return true;
    }

    return false;
  }

  /// Whether [apiPath] points at a content file that the state no longer has.
  bool _isRemovedContentFile(String apiPath, ContentState contentState) {
    const contentPrefix = 'data/content/';
    if (!apiPath.startsWith(contentPrefix)) return false;
    final key = apiPath.substring(contentPrefix.length);
    return key.isNotEmpty && !contentState.contentFiles.containsKey(key);
  }

  /// Merges only the saved file's slice into the dirty-state baseline.
  ///
  /// Skips the update when no baseline exists yet (auto-load has not
  /// completed). Does not replace the entire baseline with [savedState],
  /// which would hide unsaved changes in other files.
  void _mergeSavedFileIntoBaseline(String apiPath, ContentState savedState) {
    final baseline = _ref.read(savedBaselineProvider);
    if (baseline == null) return;
    _ref.read(savedBaselineProvider.notifier).state =
        mergeSavedFileIntoBaseline(baseline, savedState, apiPath);
  }

  /// Serializes the appropriate content for the given API path.
  Uint8List? _serializeForPath(String apiPath, ContentState contentState) {
    String? jsonString;

    if (apiPath == 'data/series.json') {
      jsonString = _serializer.serializeSeries(contentState.series);
    } else if (apiPath == 'data/books.json') {
      jsonString = _serializer.serializeBooks(contentState.books);
    } else if (apiPath == 'data/rewards.json') {
      jsonString = _serializer.serializeRewards(contentState.rewards);
    } else if (apiPath == 'data/hadiths.json') {
      jsonString = _serializer.serializeHadiths(contentState.hadiths);
    } else if (apiPath == 'data/id_counters.json') {
      jsonString = _serializer.serializeIdCounters(contentState.idCounters);
    } else if (apiPath.startsWith('data/content/')) {
      final key = apiPath.replaceFirst('data/content/', '');
      final levels = contentState.contentFiles[key];
      if (levels != null) {
        jsonString = _serializer.serializeContentFile(levels);
      }
    }

    if (jsonString == null) return null;
    return Uint8List.fromList(utf8.encode(jsonString));
  }

  /// Files waiting for a successful PUT (debounce, validation, or retry).
  bool get hasPendingSaves =>
      _pendingFiles.isNotEmpty || _blockedFiles.isNotEmpty;

  /// Enqueues every populated JSON path so a reconnect Save can PUT the
  /// in-memory tree even when auto-save never saw the import as a change.
  void queueAllFiles() {
    final current = _ref.read(contentStateProvider);
    for (final path in getChangedFiles(ContentState.empty(), current)) {
      _pendingFiles.add(path);
    }
  }

  /// Flushes all pending debounced saves immediately.
  ///
  /// Called by Ctrl/Cmd+S to force-save all pending changes without
  /// waiting for debounce timers to expire.
  ///
  /// [allFiles] also enqueues slices that never entered the debounce map
  /// (ZIP import while listening was off).
  ///
  /// Files with ERROR-level validation issues are skipped and remain pending.
  Future<void> flushPendingSaves({bool allFiles = false}) async {
    if (allFiles) {
      queueAllFiles();
    }
    // Cancel all timers
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();

    if (_pendingFiles.isEmpty) return;

    // Bağlantı yoksa kuyruğu olduğu gibi bırak. Burada temizlemek, bağlantı
    // gelince yapılacak flush'ta kaydedilecek hiçbir şey kalmaması demekti.
    if (!_ref.read(isServerConnectedProvider)) return;

    // Collect all pending files and clear the set
    final filesToSave = Set<String>.from(_pendingFiles);
    _pendingFiles.clear();

    // Filter out files that have ERROR-level validation issues
    final validationIssues = _ref.read(validationResultsProvider);
    final blockedFiles = <String>{};
    for (final apiPath in filesToSave) {
      if (!isSaveAllowedForFile(apiPath, validationIssues)) {
        blockedFiles.add(apiPath);
      }
    }

    // Keep blocked files in pending for later retry
    _pendingFiles.addAll(blockedFiles);
    _blockedFiles.addAll(blockedFiles);
    final allowedFiles = filesToSave.difference(blockedFiles);

    if (allowedFiles.isEmpty) {
      if (blockedFiles.isNotEmpty && mounted) {
        state = SaveStatus.error;
      }
      return;
    }

    if (mounted) {
      state = SaveStatus.saving;
    }

    final client = _ref.read(assetServerClientProvider);
    final contentState = _ref.read(contentStateProvider);
    final failedFiles = <String>{};

    for (final apiPath in allowedFiles) {
      try {
        if (await _writeFile(client, apiPath, contentState)) {
          _mergeSavedFileIntoBaseline(apiPath, contentState);
        }
        _blockedFiles.remove(apiPath);
      } catch (_) {
        // One rejected file must not cancel the rest of the batch.
        failedFiles.add(apiPath);
      }
    }

    // Failed writes stay pending so the next flush retries them.
    _pendingFiles.addAll(failedFiles);
    _blockedFiles.addAll(failedFiles);

    if (!mounted) return;

    if (_blockedFiles.isNotEmpty) {
      state = SaveStatus.error;
      return;
    }

    state = SaveStatus.saved;
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted && state == SaveStatus.saved) {
        state = SaveStatus.idle;
      }
    });
  }

  @override
  void dispose() {
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();
    _pendingFiles.clear();
    _blockedFiles.clear();
    super.dispose();
  }
}

// =============================================================================
// Providers
// =============================================================================

/// Provider for the auto-save controller that manages debounced saves.
final autoSaveControllerProvider =
    StateNotifierProvider<AutoSaveController, SaveStatus>(
  (ref) => AutoSaveController(ref),
);

/// Convenience provider exposing just the save status.
final saveStatusProvider = Provider<SaveStatus>((ref) {
  return ref.watch(autoSaveControllerProvider);
});

/// Whether any auto-save channel is currently failing.
///
/// A write blocked by validation is only reported through its own status
/// provider, so every channel has to be listed here — a missing one fails
/// silently as soon as the user leaves the screen that owns it.
final hasSaveErrorProvider = Provider<bool>((ref) {
  return ref.watch(saveStatusProvider) == SaveStatus.error ||
      ref.watch(feedbackSaveStatusProvider) == FeedbackSaveStatus.error ||
      ref.watch(gameConfigSaveStatusProvider) == GameConfigSaveStatus.error;
});

/// Anything that must not be discarded without a prompt.
///
/// [isDirtyProvider] only compares quiz [ContentState] to the baseline, so
/// feedback / game_config pending writes and a never-baselined local tree
/// were invisible to beforeunload and the reconnect dialog.
final hasUnsavedWorkProvider = Provider<bool>((ref) {
  if (ref.watch(isDirtyProvider)) return true;
  if (ref.watch(hasSaveErrorProvider)) return true;

  final baseline = ref.watch(savedBaselineProvider);
  final content = ref.watch(contentStateProvider);
  if (baseline == null && content.hasAnyContent) return true;

  ref.watch(saveStatusProvider);
  ref.watch(feedbackSaveStatusProvider);
  ref.watch(gameConfigSaveStatusProvider);
  ref.watch(feedbackContentProvider);
  ref.watch(gameConfigProvider);

  if (ref.read(autoSaveControllerProvider.notifier).hasPendingSaves) {
    return true;
  }
  if (ref.read(feedbackAutoSaveProvider.notifier).hasPendingChange) {
    return true;
  }
  if (ref.read(gameConfigAutoSaveProvider.notifier).hasPendingChange) {
    return true;
  }
  return false;
});

/// ZIP / keep-local session that has not been GET-loaded from the server.
final hasUnsyncedLocalSessionProvider = Provider<bool>((ref) {
  ref.watch(autoLoadProvider);
  final notifier = ref.read(autoLoadProvider.notifier);
  return notifier.hasLoadedOnce && !notifier.loadedFromServer;
});
