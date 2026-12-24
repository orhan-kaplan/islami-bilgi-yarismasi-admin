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
import 'file_versions_provider.dart';
import 'game_config_auto_save_providers.dart';
import 'game_config_providers.dart';
import 'history_providers.dart';
import 'id_counters_sync_providers.dart';
import 'reconnect_gate_provider.dart';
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
  Timer? _resetStatus;
  final Map<String, Timer> _debounceTimers = {};
  final Set<String> _pendingFiles = {};

  /// Files that did not reach disk because of validation or a failed write.
  ///
  /// [_pendingFiles] also holds files still in their debounce window, so
  /// "saved" may only be shown while this set is empty.
  final Set<String> _blockedFiles = {};

  /// Blocked files whose last write failed permanently (403/409/412/415).
  final Set<String> _rejectedFiles = {};

  /// The write currently running per path.
  final Map<String, Future<bool>> _inFlight = {};

  // The UI's saved baseline can also move on an offline ZIP download.
  // Only successful GETs and writes prove what the server actually holds.
  ContentState? _serverState;
  // A partial ZIP upload can confirm levels without confirming any catalog.
  bool _catalogKnown = false;

  static const _catalog = 'data/books.json';
  final _uploading = <String>{};
  bool _waitingForContent = false;

  bool get _canWrite =>
      _ref.read(isServerConnectedProvider) &&
      _ref.read(reconnectGateProvider) == ReconnectGate.open &&
      _ref.read(autoLoadProvider) != AutoLoadStatus.loading;

  bool _listening = false;
  final JsonSerializer _serializer = JsonSerializer();

  static const Duration _debounceDuration = Duration(seconds: 2);

  /// Initializes the controller by waiting for auto-load to complete,
  /// then starts listening to content state changes.
  void _init() {
    // Instantiates the counters sync so it starts its merge on connect, not
    // only on the first counters write.
    _ref.read(serverIdCountersSyncProvider);

    _ref.listen(reconnectGateProvider, (previous, next) {
      if (next == ReconnectGate.open) {
        for (final path in _pendingFiles.toList()) {
          if (!_rejectedFiles.contains(path)) _scheduleDebouncedSave(path);
        }
      }
    });
    if (_ref.read(autoLoadCompleteProvider)) _startListening();
    _ref.listen<AutoLoadStatus>(autoLoadProvider, (previous, next) {
      if (next != AutoLoadStatus.loaded) return;
      if (_listening && previous == AutoLoadStatus.loading) {
        // Only a successful reload supersedes pending work. A failed
        // reload leaves the local queue and its version preconditions intact.
        for (final timer in _debounceTimers.values) {
          timer.cancel();
        }
        _debounceTimers.clear();
        for (final path in _blockedFiles) {
          clearSaveFailure(_ref, path);
        }
        _pendingFiles.clear();
        _blockedFiles.clear();
        _rejectedFiles.clear();
        _serverState = _ref.read(savedBaselineProvider);
        _catalogKnown = _serverState != null;
        _waitingForContent = false;
        state = SaveStatus.idle;
        final baseline = _ref.read(savedBaselineProvider);
        if (baseline != null) {
          _onContentChanged(baseline, _ref.read(contentStateProvider));
        }
      } else {
        _startListening();
      }
    });
  }

  /// Starts listening to content state and validation changes (once).
  void _startListening() {
    if (_listening) return;
    _listening = true;
    if (_ref.read(autoLoadProvider.notifier).loadedFromServer) {
      _catalogKnown = true;
      _serverState = _ref.read(savedBaselineProvider) ??
          _ref.read(contentStateProvider);
    }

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
    if (!_canWrite) return;

    if (mounted) state = SaveStatus.saving;
    final saved = await _saveOne(apiPath);
    if (mounted &&
        saved &&
        _waitingForContent &&
        apiPath.startsWith('data/content/') &&
        !_debounceTimers.containsKey(_catalog) &&
        _catalogReady(_ref.read(contentStateProvider))) {
      await _saveOne(_catalog);
    }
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

    if (!_canWrite) {
      _pendingFiles.add(apiPath);
      return false;
    }

    // Validation gate: ERROR-level issues keep the file pending.
    if (!_isWriteAllowed(apiPath, _ref.read(validationResultsProvider))) {
      _pendingFiles.add(apiPath);
      _blockedFiles.add(apiPath);
      return false;
    }
    _pendingFiles.remove(apiPath);

    final upload = apiPath.startsWith('data/content/') &&
        !_isRemovedContentFile(apiPath, _ref.read(contentStateProvider));
    if (upload) _uploading.add(apiPath);
    final write = _ref.read(fileVersionsProvider).track(_write(apiPath));
    _inFlight[apiPath] = write;
    try {
      return await write;
    } finally {
      if (upload) _uploading.remove(apiPath);
      if (identical(_inFlight[apiPath], write)) _inFlight.remove(apiPath);
    }
  }

  /// Existing references are independent of edits to their levels. For a
  /// new reference, require the exact validated slice to have reached disk.
  Iterable<String> _newReferences(ContentState current) {
    final existing = _serverState?.books
        .map((book) => (book.id, book.contentFile))
        .toSet();
    return current.books
        .where((book) => existing?.contains((book.id, book.contentFile)) != true)
        .map((book) => book.contentFile);
  }

  bool _catalogReady(ContentState current) {
    for (final name in _newReferences(current)) {
      final path = 'data/content/$name';
      if (!current.contentFiles.containsKey(name) ||
          _serverState?.contentFiles[name] != current.contentFiles[name] ||
          _pendingFiles.contains(path) ||
          _blockedFiles.contains(path) ||
          !_isWriteAllowed(path, _ref.read(validationResultsProvider))) {
        return false;
      }
    }
    return true;
  }

  Future<bool> _write(String apiPath) async {
    if (apiPath == _catalog) {
      // Only uploads can be prerequisites. Deletes already wait on the
      // catalog and must never be awaited here.
      final uploads = [
        for (final name in _newReferences(_ref.read(contentStateProvider)))
          if (_uploading.contains('data/content/$name'))
            _inFlight['data/content/$name']!,
      ];
      if (uploads.isNotEmpty) await Future.wait(uploads);
      if (!mounted) return false;
      _waitingForContent = !_catalogReady(_ref.read(contentStateProvider));
      if (_waitingForContent ||
          !_canWrite ||
          !_isWriteAllowed(apiPath, _ref.read(validationResultsProvider))) {
        _pendingFiles.add(apiPath);
        _blockedFiles.add(apiPath);
        return false;
      }
    }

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
    if (!mounted) return false;
    if (!_canWrite) {
      _pendingFiles.add(apiPath);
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
        _ref.read(contentStateProvider.notifier).forgetLocalIds();
        written = contentState.copyWith(idCounters: counters);
        _mergeSavedFileIntoBaseline(apiPath, written);
      } else if (await _writeFile(client, apiPath, contentState)) {
        _mergeSavedFileIntoBaseline(apiPath, contentState);
      }
      if (!mounted) return true;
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
    bool? listedOnServer() => _catalogKnown
        ? _serverState?.books.any((b) => b.contentFile == key)
        : null;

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
    _resetStatus?.cancel();
    _resetStatus = Timer(const Duration(seconds: 2), () {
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
      await _ref.read(fileVersionsProvider).write(client, apiPath, bytes);
      return true;
    }

    if (_isRemovedContentFile(apiPath, contentState)) {
      final key = apiPath.substring('data/content/'.length);
      // A discarded ZIP-only draft gives no authority to remove a file
      // with the same name on a server this tab never read.
      if (_serverState?.contentFiles.containsKey(key) == true) {
        await _ref.read(fileVersionsProvider).delete(client, apiPath);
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
    if (apiPath == _catalog) _catalogKnown = true;
    _serverState = mergeSavedFileIntoBaseline(
      _serverState ?? ContentState.empty(), savedState, apiPath,
    );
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
  ///
  /// [imported] are the files the author confirmed importing (by default the
  /// whole tree); they replace whatever the server holds at those paths.
  void queueAllFiles({Iterable<String>? imported}) {
    final paths = _queueAll();
    (imported ?? paths).forEach(_ref.read(fileVersionsProvider).allowReplace);
    for (final path in paths) {
      _scheduleDebouncedSave(path);
    }
  }

  /// The files [flushPendingSaves] would write now that the server may
  /// already hold without this tab ever having read them.
  Iterable<String> unreadTargets({bool allFiles = false}) {
    final current = _ref.read(contentStateProvider);
    final issues = _ref.read(validationResultsProvider);
    final versions = _ref.read(fileVersionsProvider);
    return {
      ..._pendingFiles,
      if (allFiles) ...getChangedFiles(ContentState.empty(), current),
    }.where((path) =>
        // The counters are always read and merged before they are written.
        path != idCountersApiPath &&
        versions.mayHideUnread(path) &&
        !_isRemovedContentFile(path, current) &&
        _isWriteAllowed(path, issues));
  }

  List<String> _queueAll() {
    final current = _ref.read(contentStateProvider);
    if (_ref.read(savedBaselineProvider) == null) {
      _ref.read(savedBaselineProvider.notifier).state = ContentState.empty();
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

    // A previous catalog save may be waiting on an older snapshot of the
    // same upload. Count the newer publication in this flush instead.
    if (_inFlight.containsKey(_catalog) &&
        _newReferences(_ref.read(contentStateProvider)).any(
          (name) => _pendingFiles.contains('data/content/$name'),
        )) {
      _pendingFiles.add(_catalog);
    }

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
    if (!_canWrite) return false;

    final filesToSave = Set<String>.from(_pendingFiles);
    _rejectedFiles.removeAll(filesToSave);

    // Filter out files that have ERROR-level validation issues
    final validationIssues = _ref.read(validationResultsProvider);
    final blockedFiles = <String>{
      for (final apiPath in filesToSave)
        if (!_isWriteAllowed(apiPath, validationIssues)) apiPath,
    };

    // Blocked files remain pending until the next attempt.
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

    // Finish this batch's uploads (including any serialized behind older
    // writes) before publishing the latest catalog. Keep deferred paths
    // pending so a concurrent flush can see the same dependencies.
    final current = _ref.read(contentStateProvider);
    final removals = {
      for (final path in allowedFiles)
        if (_isRemovedContentFile(path, current)) path,
    };
    final uploads = {
      for (final path in allowedFiles)
        if (path.startsWith('data/content/') && !removals.contains(path)) path,
    };
    final otherWrites = [
      for (final path in allowedFiles)
        if (path != _catalog &&
            !removals.contains(path) &&
            !uploads.contains(path))
          _saveOne(path),
      ...running.values,
    ];
    final results = (await Future.wait(uploads.map(_saveOne))).toList();
    if (allowedFiles.contains(_catalog)) {
      // Another flush may have taken responsibility for publishing while
      // this one waited for the content. Both must observe its outcome.
      if (_pendingFiles.contains(_catalog)) {
        results.add(await _saveOne(_catalog));
      } else {
        final publication = _inFlight[_catalog];
        if (publication != null) results.add(await publication);
      }
    }
    results.addAll(await Future.wait([
      ...otherWrites,
      ...removals.map(_saveOne),
    ]));

    _publishStatus();
    return blockedFiles.isEmpty && results.every((ok) => ok);
  }

  @override
  void dispose() {
    _resetStatus?.cancel();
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
