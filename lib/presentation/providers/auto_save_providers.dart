import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/content_state.dart';
import '../../data/services/asset_server_client.dart';
import '../../data/services/content_file_mapping.dart';
import '../../data/services/content_validator.dart';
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
import 'id_counters_sync_providers.dart';
import 'save_failure_providers.dart';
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
/// 1. Only starts listening AFTER [autoLoadCompleteProvider] is true (once,
///    however often the content is reloaded)
/// 2. Only saves when [isServerConnectedProvider] is true
/// 3. On content change: determines which files changed using [getChangedFiles]
/// 4. For each changed file: starts/resets a 2-second debounce timer
/// 5. When timer fires: serializes the latest state and PUTs it to the server
/// 6. Never runs two writes of one path at once: a save requested while that
///    path is in flight waits for it and then writes the state of that moment,
///    so the last write always carries the latest edit
/// 7. Tracks save status: idle → saving → saved (or error), and the reason of
///    every failed write in [saveFailuresProvider]
/// 8. [flushPendingSaves]: cancels all timers and immediately saves all
///    pending files; writes already running count towards its result
/// 9. On successful save: merges that file's slice into [savedBaselineProvider]
/// 10. Deletes a removed book's content file only after `books.json` without
///    it was written, so no server copy of books.json points at a missing file
///
/// A write the server refused with a status repeating cannot fix (see
/// [SaveFailure.isPermanent]) is not retried when an unrelated edit re-runs
/// validation; a new edit of that file or a manual save retries it.
class AutoSaveController extends StateNotifier<SaveStatus> {
  AutoSaveController(this._ref) : super(SaveStatus.idle) {
    _init();
  }

  final Ref _ref;
  final Map<String, Timer> _debounceTimers = {};
  final Set<String> _pendingFiles = {};

  /// Files that did not reach disk because of validation or a failed write.
  ///
  /// [_pendingFiles] also holds files still in their debounce window, so
  /// "saved" may only be shown while this set is empty.
  final Set<String> _blockedFiles = {};

  /// Blocked files whose last write failed permanently (403/409/415).
  final Set<String> _rejectedFiles = {};

  /// The write currently running per path.
  final Map<String, Future<bool>> _inFlight = {};

  /// True while the baseline's books slice is the empty placeholder from
  /// [queueAllFiles] rather than what the server holds; cleared by the first
  /// successful books.json write.
  bool _booksBaselineIsPlaceholder = false;

  bool _listening = false;
  final JsonSerializer _serializer = JsonSerializer();

  static const Duration _debounceDuration = Duration(seconds: 2);

  /// Initializes the controller by waiting for auto-load to complete,
  /// then starts listening to content state changes.
  void _init() {
    // Instantiates the counters sync so it starts its merge on connect, not
    // only on the first counters write.
    _ref.read(serverIdCountersSyncProvider);

    // If auto-load is already complete, start listening immediately
    final autoLoadComplete = _ref.read(autoLoadCompleteProvider);
    if (autoLoadComplete) {
      _startListening();
      return;
    }

    // Otherwise, wait for auto-load to complete. A reload leaves and
    // re-enters "loaded"; [_startListening] only subscribes the first time.
    _ref.listen<bool>(autoLoadCompleteProvider, (previous, next) {
      if (next == true && previous != true) {
        _startListening();
      }
    });
  }

  /// Starts listening to content state and validation changes (once).
  void _startListening() {
    if (_listening) return;
    _listening = true;

    _ref.listen<ContentState>(contentStateProvider, (previous, next) {
      if (previous == null) return;
      _onContentChanged(previous, next);
    });

    // Listen to freshly recomputed validation results so any file previously
    // blocked by a cross-file validation error (e.g. a book waiting for its
    // target series to be created) is automatically rescheduled once valid.
    _ref.listen<List<ValidationIssue>>(validationResultsProvider,
        (previous, next) {
      if (_blockedFiles.isEmpty) return;
      for (final blockedPath in _blockedFiles.toList()) {
        if (_rejectedFiles.contains(blockedPath)) continue;
        if (_isWriteAllowed(blockedPath, next)) {
          _scheduleDebouncedSave(blockedPath);
        }
      }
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

  void _scheduleDebouncedSave(String filePath) {
    _pendingFiles.add(filePath);
    _debounceTimers[filePath]?.cancel();
    _debounceTimers[filePath] = Timer(_debounceDuration, () {
      _saveFile(filePath);
    });
  }

  void _onContentChanged(ContentState previous, ContentState current) {
    final changedFiles = getChangedFiles(previous, current);

    for (final filePath in changedFiles) {
      // A new edit of the file is worth another attempt even after a
      // permanent rejection.
      _rejectedFiles.remove(filePath);
      _scheduleDebouncedSave(filePath);
    }
  }

  /// Whether [apiPath] may be written under [issues].
  ///
  /// ERROR-level issues of the file block it. Deleting a removed book's
  /// content file additionally waits until `books.json` may be saved:
  /// while books.json is blocked the server copy still lists the file. The
  /// delete itself also waits for books.json to be written (see
  /// [_removalRecordedInBooks]).
  bool _isWriteAllowed(String apiPath, List<ValidationIssue> issues) {
    if (!isSaveAllowedForFile(apiPath, issues)) return false;
    if (_isRemovedContentFile(apiPath, _ref.read(contentStateProvider))) {
      return isSaveAllowedForFile('data/books.json', issues);
    }
    return true;
  }

  /// Saves a single file to the server after its debounce window.
  Future<void> _saveFile(String apiPath) async {
    _debounceTimers.remove(apiPath);

    // Double-check connectivity before saving
    if (!_ref.read(isServerConnectedProvider)) return;

    if (mounted) state = SaveStatus.saving;
    await _saveOne(apiPath);
    _publishStatus();
  }

  /// Writes [apiPath] once no other write of it is running; returns whether
  /// the file is now on the server.
  ///
  /// The state is read when the write starts, after any earlier write of
  /// the same path has finished, so concurrent requests collapse into
  /// sequential writes that end with the latest state.
  Future<bool> _saveOne(String apiPath) async {
    while (_inFlight[apiPath] != null) {
      await _inFlight[apiPath];
    }
    if (!mounted) return false;

    // Validation gate: ERROR-level issues keep the file pending.
    if (!_isWriteAllowed(apiPath, _ref.read(validationResultsProvider))) {
      _pendingFiles.add(apiPath);
      _blockedFiles.add(apiPath);
      return false;
    }
    _pendingFiles.remove(apiPath);

    final write = _write(apiPath);
    _inFlight[apiPath] = write;
    try {
      return await write;
    } finally {
      if (identical(_inFlight[apiPath], write)) _inFlight.remove(apiPath);
    }
  }

  Future<bool> _write(String apiPath) async {
    if (_isRemovedContentFile(apiPath, _ref.read(contentStateProvider)) &&
        !await _removalRecordedInBooks(apiPath)) {
      // The server's books.json still lists the file: deleting it now would
      // leave that copy pointing at nothing. Stays pending until books.json
      // is written.
      if (!mounted) return false;
      _pendingFiles.add(apiPath);
      _blockedFiles.add(apiPath);
      return false;
    }
    final contentState = _ref.read(contentStateProvider);
    try {
      final client = _ref.read(assetServerClientProvider);
      var written = contentState;
      if (apiPath == idCountersApiPath) {
        // Conditional write that re-reads and max-merges on 412, so the
        // server counters are never lowered.
        final counters =
            await _ref.read(serverIdCountersSyncProvider).writeCounters();
        written = contentState.copyWith(idCounters: counters);
        _mergeSavedFileIntoBaseline(apiPath, written);
      } else if (await _writeFile(client, apiPath, contentState)) {
        _mergeSavedFileIntoBaseline(apiPath, contentState);
      }
      if (!mounted) return true;
      if (apiPath == 'data/books.json') _booksBaselineIsPlaceholder = false;
      _blockedFiles.remove(apiPath);
      _rejectedFiles.remove(apiPath);
      clearSaveFailure(_ref, apiPath);
      _dropIfUnchangedSince(apiPath, written);
      return true;
    } catch (e) {
      // Keep the file pending so a later flush can retry it. Dropping it here
      // would strand the edit in browser memory with no way to re-save.
      if (!mounted) return false;
      _pendingFiles.add(apiPath);
      _blockedFiles.add(apiPath);
      final failure = recordSaveFailure(_ref, apiPath, e);
      if (failure.isPermanent) _rejectedFiles.add(apiPath);
      return false;
    }
  }

  /// Whether `books.json` on the server no longer lists the removed content
  /// file at [apiPath], writing books.json first when it does.
  ///
  /// Validation allowing books.json is not enough: the write itself may still
  /// fail (5xx, offline), and the content file must outlive every server copy
  /// of books.json that references it. The saved baseline tracks what the
  /// server holds; without one, a successful books.json write is the proof.
  Future<bool> _removalRecordedInBooks(String apiPath) async {
    const booksPath = 'data/books.json';
    final key = apiPath.substring('data/content/'.length);
    // `null`: unknown, so only a successful books.json write counts. That is
    // the case without a baseline and with the empty placeholder baseline of
    // [queueAllFiles], whose (empty) books slice says nothing about the
    // server's books.json.
    bool? listedOnServer() {
      if (_booksBaselineIsPlaceholder) return null;
      return _ref
          .read(savedBaselineProvider)
          ?.books
          .any((b) => b.contentFile == key);
    }

    final running = _inFlight[booksPath];
    if (running != null) {
      // A books.json write already under way decides it when the baseline
      // can tell what it wrote; with no baseline it may have carried the
      // state from before the removal, so one more write follows below.
      if (!await running || !mounted) return false;
      if (listedOnServer() == false) return true;
    }
    if (listedOnServer() == false) return true;
    // A permanent rejection is retried only by an edit or a manual save of
    // books.json itself, not as a side effect of this delete.
    if (_rejectedFiles.contains(booksPath)) return false;
    final written = await _saveOne(booksPath);
    return written && listedOnServer() != true;
  }

  /// Cancels a save queued for [apiPath] while it was being written when
  /// the state did not change that file since [written] (e.g. the counters
  /// merge a conditional write performed itself).
  void _dropIfUnchangedSince(String apiPath, ContentState written) {
    final current = _ref.read(contentStateProvider);
    if (getChangedFiles(written, current).contains(apiPath)) return;
    _debounceTimers.remove(apiPath)?.cancel();
    _pendingFiles.remove(apiPath);
  }

  void _publishStatus() {
    if (!mounted) return;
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

  /// Enqueues every populated JSON path and schedules their saves, so an
  /// import is written even when auto-save never saw it as a change (content
  /// identical to the loaded tree, or listening was off).
  ///
  /// With no saved baseline yet (a session never loaded from the server),
  /// the empty tree becomes the baseline: every file then reads unsaved until
  /// it is written, and clean once all of them are, instead of staying
  /// "unsaved" for good.
  void queueAllFiles() {
    for (final path in _queueAll()) {
      _scheduleDebouncedSave(path);
    }
  }

  List<String> _queueAll() {
    final current = _ref.read(contentStateProvider);
    if (_ref.read(savedBaselineProvider) == null) {
      _ref.read(savedBaselineProvider.notifier).state = ContentState.empty();
      _booksBaselineIsPlaceholder = true;
    }
    final paths = getChangedFiles(ContentState.empty(), current);
    _pendingFiles.addAll(paths);
    return paths;
  }

  /// Flushes all pending debounced saves immediately; completes with whether
  /// every file is now on the server (nothing blocked by validation, nothing
  /// rejected, server reachable).
  ///
  /// Called by Ctrl/Cmd+S to force-save all pending changes without
  /// waiting for debounce timers to expire. A manual save also retries files
  /// whose last write was rejected permanently.
  ///
  /// [allFiles] also enqueues slices that never entered the debounce map
  /// (ZIP import while listening was off).
  ///
  /// Files with ERROR-level validation issues are skipped and remain pending.
  Future<bool> flushPendingSaves({bool allFiles = false}) async {
    if (allFiles) {
      _queueAll();
    }
    // Cancel all timers
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();

    // Writes already running (a debounced save, an earlier flush) are part
    // of "everything is on the server": their outcome counts too.
    final running = {
      for (final entry in _inFlight.entries)
        if (!_pendingFiles.contains(entry.key)) entry.key: entry.value,
    };
    Future<bool> runningOk() async =>
        (await Future.wait(running.values)).every((ok) => ok);

    if (_pendingFiles.isEmpty) {
      final ok = await runningOk();
      return ok && _blockedFiles.isEmpty;
    }

    // Without a connection the queue stays as it is; clearing it here would
    // leave nothing to save once the connection is back.
    if (!_ref.read(isServerConnectedProvider)) return false;

    final filesToSave = Set<String>.from(_pendingFiles);
    _pendingFiles.clear();
    _rejectedFiles.removeAll(filesToSave);

    // Filter out files that have ERROR-level validation issues
    final validationIssues = _ref.read(validationResultsProvider);
    final blockedFiles = <String>{
      for (final apiPath in filesToSave)
        if (!_isWriteAllowed(apiPath, validationIssues)) apiPath,
    };

    // Keep blocked files in pending for later retry
    _pendingFiles.addAll(blockedFiles);
    _blockedFiles.addAll(blockedFiles);
    final allowedFiles = filesToSave.difference(blockedFiles);

    if (allowedFiles.isEmpty) {
      if (blockedFiles.isNotEmpty && mounted) {
        state = SaveStatus.error;
      }
      final ok = await runningOk();
      return ok && blockedFiles.isEmpty;
    }

    if (mounted) {
      state = SaveStatus.saving;
    }

    // One rejected file must not cancel the rest of the batch.
    final results = await Future.wait([
      ...allowedFiles.map(_saveOne),
      for (final entry in running.entries)
        if (!allowedFiles.contains(entry.key)) entry.value,
    ]);

    _publishStatus();
    return blockedFiles.isEmpty && results.every((ok) => ok);
  }

  @override
  void dispose() {
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();
    _pendingFiles.clear();
    _blockedFiles.clear();
    _rejectedFiles.clear();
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

/// Tracks whether the currently open edit form in Content Explorer has unsaved
/// draft field modifications that have not yet been committed to [ContentState].
final formDraftDirtyProvider = StateProvider<bool>((ref) => false);

/// Anything that must not be discarded without a prompt.
///
/// [isDirtyProvider] only compares quiz [ContentState] to the baseline, so
/// feedback / game_config pending writes, unsaved form drafts, and a
/// never-baselined local tree were invisible to beforeunload and the reconnect
/// dialog.
final hasUnsavedWorkProvider = Provider<bool>((ref) {
  if (ref.watch(formDraftDirtyProvider)) return true;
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

/// Sidecar files that a save skips because they were never loaded.
///
/// `game_config.json` / `feedback.json` are only written once read from the
/// server or imported (see [gameConfigWritableProvider] and
/// [feedbackWritableProvider]). A skipped write is not a save error, so the
/// save actions name these files instead of leaving the user to assume they
/// were written.
final unwritableSidecarFilesProvider = Provider<List<String>>((ref) {
  return [
    if (!ref.watch(gameConfigWritableProvider)) 'game_config.json',
    if (!ref.watch(feedbackWritableProvider)) 'feedback.json',
  ];
});

/// Snackbar text for a save action: [base], plus the files it skips.
String saveSnackBarMessage(String base, List<String> skippedFiles) {
  if (skippedFiles.isEmpty) return base;
  return '$base Skipped ${skippedFiles.join(' and ')}: not loaded from the '
      'server (reload or import them first).';
}

/// ZIP / keep-local session that has not been GET-loaded from the server.
final hasUnsyncedLocalSessionProvider = Provider<bool>((ref) {
  ref.watch(autoLoadProvider);
  final notifier = ref.read(autoLoadProvider.notifier);
  return notifier.hasLoadedOnce && !notifier.loadedFromServer;
});
