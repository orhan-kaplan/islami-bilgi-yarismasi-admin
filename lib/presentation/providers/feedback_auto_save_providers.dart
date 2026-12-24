import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/feedback_models.dart';
import 'asset_server_providers.dart';
import 'connectivity_providers.dart';
import 'file_versions_provider.dart';
import 'reconnect_gate_provider.dart';
import 'save_failure_providers.dart';
import 'feedback_content_providers.dart';

// =============================================================================
// Feedback Save Status
// =============================================================================

/// Status of the feedback auto-save system.
enum FeedbackSaveStatus { idle, saving, saved, error }

/// Whether the in-memory feedback may be written to `data/feedback.json`.
///
/// Only once it was read from the server, the server had no file
/// ([FeedbackLoadStatus.empty]), or it was imported/created via
/// [FeedbackLoadNotifier.markLoaded]. Before that, or after a failed read, the
/// state is [FeedbackContentState.empty] and writing it would wipe the file.
/// (Validation happens to reject that empty document today; this guard does
/// not rely on it.)
final feedbackWritableProvider = Provider<bool>((ref) {
  final status = ref.watch(feedbackLoadProvider);
  return status == FeedbackLoadStatus.loaded ||
      status == FeedbackLoadStatus.empty;
});

// =============================================================================
// FeedbackAutoSaveController
// =============================================================================

/// Lifecycle-aware controller that manages debounced auto-save for feedback content.
///
/// Listens to [feedbackContentProvider] state changes, debounces for 2 seconds,
/// then serializes and saves `data/feedback.json` to the asset server.
///
/// The controller:
/// 1. Only starts listening AFTER [feedbackLoadProvider] is loaded or empty
/// 2. Only saves when [isServerConnectedProvider] is true
/// 3. On state change: starts/resets a 2-second debounce timer
/// 4. When timer fires: validates data, then serializes and PUTs to server
/// 5. Blocks save if validation fails (errors exist)
/// 6. Tracks save status: idle → saving → saved (or error)
class FeedbackAutoSaveController extends StateNotifier<FeedbackSaveStatus> {
  FeedbackAutoSaveController(this._ref) : super(FeedbackSaveStatus.idle) {
    _init();
  }

  final Ref _ref;
  Timer? _resetStatus;
  Timer? _debounceTimer;
  bool _hasPendingChange = false;
  int _changeVersion = 0;
  int _savedVersion = 0;
  Future<bool>? _inFlightSave;
  bool _listening = false;

  bool get hasPendingChange =>
      _hasPendingChange || _changeVersion != _savedVersion;

  static const Duration _debounceDuration = Duration(seconds: 2);

  bool get _canWrite =>
      _ref.read(isServerConnectedProvider) &&
      _ref.read(reconnectGateProvider) == ReconnectGate.open &&
      _ref.read(feedbackWritableProvider);

  void _init() {
    _ref.listen(reconnectGateProvider, (previous, next) {
      if (previous == ReconnectGate.reloading && next == ReconnectGate.open &&
          hasPendingChange) {
        _scheduleSave();
      }
    });
    if (_ref.read(feedbackWritableProvider)) _startListening();
    _ref.listen<FeedbackLoadStatus>(feedbackLoadProvider, (previous, next) {
      if (next != FeedbackLoadStatus.loaded &&
          next != FeedbackLoadStatus.empty) {
        return;
      }
      if (_listening && previous == FeedbackLoadStatus.loading) {
        // A successful reload replaces the draft and cancels its old timer.
        _debounceTimer?.cancel();
        _debounceTimer = null;
        _savedVersion = ++_changeVersion;
        _hasPendingChange = false;
        clearSaveFailure(_ref, 'data/feedback.json');
        state = FeedbackSaveStatus.idle;
      }
      _startListening();
    });
  }

  void _startListening() {
    // A reload leaves and re-enters the ready state; subscribe only once.
    if (_listening) return;
    _listening = true;
    _ref.listen<FeedbackContentState>(feedbackContentProvider,
        (previous, next) {
      if (previous == null ||
          _ref.read(feedbackLoadProvider) == FeedbackLoadStatus.loading) {
        return;
      }
      _onContentChanged();
    });
  }

  /// Schedules a debounced save when content changes.
  ///
  /// Bağlantı yokken de işaretlenir; yazma [_saveFile] içinde yine bağlantıya
  /// bakar. Aksi halde bağlantı kopukken yapılan düzenleme hiç kuyruğa
  /// girmiyor, yeniden bağlanınca da kaydedilmiyordu.
  void _onContentChanged() {
    _changeVersion++;
    _hasPendingChange = true;
    _scheduleSave();
  }

  void _scheduleSave() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounceDuration, () {
      _runSerializedSave(flushImmediate: false);
    });
  }

  Future<void> _runSerializedSave({
    required bool flushImmediate,
    bool force = false,
  }) async {
    if (!flushImmediate) {
      _debounceTimer = null;
    }

    while (_inFlightSave != null) {
      await _inFlightSave;
    }

    while (force || hasPendingChange) {
      if (flushImmediate) {
        _debounceTimer?.cancel();
        _debounceTimer = null;
      } else if (_debounceTimer != null) {
        // Another edit started a fresh debounce timer; let it coalesce.
        return;
      }

      final shouldForce = force;
      force = false;
      final saveFuture = _ref
          .read(fileVersionsProvider)
          .track(_saveOnce(force: shouldForce));
      _inFlightSave = saveFuture;
      final shouldContinue = await saveFuture;
      if (identical(_inFlightSave, saveFuture)) {
        _inFlightSave = null;
      }
      if (!shouldContinue) break;
    }
  }

  /// Validates and writes a single snapshot of `feedback.json`.
  /// Returns `true` if a newer edit arrived while this snapshot was running
  /// and should be saved immediately.
  Future<bool> _saveOnce({bool force = false}) async {
    if (!mounted) return false;
    if (!_canWrite) return false;
    if (!force && !hasPendingChange) return false;

    final targetVersion = _changeVersion;
    final contentState = _ref.read(feedbackContentProvider);

    // Validate before saving — block save if validation fails
    final errors = await validateFeedbackData(contentState);
    if (!mounted || !_canWrite) return false;
    if (errors.isNotEmpty) {
      if (_changeVersion != targetVersion) {
        // A newer edit arrived during async validation; evaluate it next.
        return _debounceTimer == null;
      }
      _hasPendingChange = true;
      recordSaveFailure(_ref, 'data/feedback.json', errors.join('; '));
      state = FeedbackSaveStatus.error;
      return false;
    }

    state = FeedbackSaveStatus.saving;

    try {
      final client = _ref.read(assetServerClientProvider);
      final jsonString =
          const JsonEncoder.withIndent('  ').convert(contentState.toJson());
      final bytes = Uint8List.fromList(utf8.encode(jsonString));

      await _ref
          .read(fileVersionsProvider)
          .write(client, 'data/feedback.json', bytes);
      clearSaveFailure(_ref, 'data/feedback.json');

      _savedVersion = targetVersion;
      _hasPendingChange = _changeVersion != _savedVersion;

      if (_hasPendingChange) {
        // Ensure a newer edit that arrived without an active timer (e.g. during
        // async validation or an explicit flush) is never stranded.
        return _debounceTimer == null;
      }

      if (mounted) {
        state = FeedbackSaveStatus.saved;
        _resetStatus?.cancel();
        _resetStatus = Timer(const Duration(seconds: 2), () {
          if (mounted && state == FeedbackSaveStatus.saved && !hasPendingChange) {
            state = FeedbackSaveStatus.idle;
          }
        });
      }
      return false;
    } catch (e) {
      _hasPendingChange = true;
      if (mounted) recordSaveFailure(_ref, 'data/feedback.json', e);
      if (mounted) {
        state = FeedbackSaveStatus.error;
      }
      return false;
    }
  }

  /// Flushes any pending debounced save immediately, serializing behind any
  /// currently in-flight PUT request.
  ///
  /// Completes with whether the file is now saved — `true` as well when there
  /// was nothing to write or the file is not writable (never loaded).
  Future<bool> flushPendingSave({bool force = false}) async {
    _debounceTimer?.cancel();
    _debounceTimer = null;

    while (_inFlightSave != null) {
      await _inFlightSave;
    }

    _debounceTimer?.cancel();
    _debounceTimer = null;

    if (!force && !hasPendingChange) return true;
    if (!_ref.read(feedbackWritableProvider)) {
      if (!hasPendingChange) return true;
      state = FeedbackSaveStatus.error;
      recordSaveFailure(_ref, 'data/feedback.json',
          'Reload failed. Your local edits are still pending.');
      return false;
    }
    if (!_canWrite) return false;

    await _runSerializedSave(flushImmediate: true, force: force);
    return mounted && state != FeedbackSaveStatus.error && !hasPendingChange;
  }

  @override
  void dispose() {
    _resetStatus?.cancel();
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _hasPendingChange = false;
    _savedVersion = _changeVersion;
    super.dispose();
  }
}

// =============================================================================
// Providers
// =============================================================================

/// Provider for the feedback auto-save controller that manages debounced saves.
final feedbackAutoSaveProvider =
    StateNotifierProvider<FeedbackAutoSaveController, FeedbackSaveStatus>(
  (ref) => FeedbackAutoSaveController(ref),
);

/// Convenience provider exposing just the feedback save status.
final feedbackSaveStatusProvider = Provider<FeedbackSaveStatus>((ref) {
  return ref.watch(feedbackAutoSaveProvider);
});
