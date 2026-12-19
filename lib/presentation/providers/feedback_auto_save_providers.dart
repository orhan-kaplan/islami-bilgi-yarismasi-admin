import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/feedback_models.dart';
import 'asset_server_providers.dart';
import 'connectivity_providers.dart';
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
  Timer? _debounceTimer;
  bool _hasPendingChange = false;
  int _changeVersion = 0;
  int _savedVersion = 0;
  Future<bool>? _inFlightSave;
  bool _listening = false;

  bool get hasPendingChange =>
      _hasPendingChange || _changeVersion != _savedVersion;

  static const Duration _debounceDuration = Duration(seconds: 2);

  /// Initializes the controller by waiting for feedback load to complete,
  /// then starts listening to feedback content state changes.
  void _init() {
    if (_isReady(_ref.read(feedbackLoadProvider))) {
      _startListening();
      return;
    }

    // Wait for feedback load to complete
    _ref.listen<FeedbackLoadStatus>(feedbackLoadProvider, (previous, next) {
      if (_isReady(next) && !_isReady(previous)) {
        _startListening();
      }
    });
  }

  /// Sunucudan okuma bittiğinde auto-save dinlemeye başlayabilir.
  ///
  /// [FeedbackLoadStatus.empty] de hazır sayılır: `feedback.json` sunucuda
  /// yokken kullanıcının oluşturduğu ilk veri aksi halde hiç kaydedilmiyordu.
  bool _isReady(FeedbackLoadStatus? status) =>
      status == FeedbackLoadStatus.loaded || status == FeedbackLoadStatus.empty;

  /// Starts listening to feedback content state changes.
  void _startListening() {
    // A reload leaves and re-enters the ready state; subscribe only once.
    if (_listening) return;
    _listening = true;
    _ref.listen<FeedbackContentState>(feedbackContentProvider,
        (previous, next) {
      if (previous == null) return;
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
    // Cancel existing timer and start a new one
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
      final saveFuture = _saveOnce(force: shouldForce);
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
    if (!_ref.read(feedbackWritableProvider)) return false;
    if (!_ref.read(isServerConnectedProvider)) return false;
    if (!force && !hasPendingChange) return false;

    final targetVersion = _changeVersion;
    final contentState = _ref.read(feedbackContentProvider);

    // Validate before saving — block save if validation fails
    final errors = await validateFeedbackData(contentState);
    if (!mounted) return false;
    if (errors.isNotEmpty) {
      if (_changeVersion != targetVersion) {
        // A newer edit arrived during async validation; evaluate it next.
        return _debounceTimer == null;
      }
      _hasPendingChange = true;
      state = FeedbackSaveStatus.error;
      return false;
    }

    state = FeedbackSaveStatus.saving;

    try {
      final client = _ref.read(assetServerClientProvider);
      final jsonString =
          const JsonEncoder.withIndent('  ').convert(contentState.toJson());
      final bytes = Uint8List.fromList(utf8.encode(jsonString));

      await client.putFile('data/feedback.json', bytes);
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
        Future.delayed(const Duration(seconds: 2), () {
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
    if (!_ref.read(feedbackWritableProvider)) return true;
    if (!_ref.read(isServerConnectedProvider)) return false;

    await _runSerializedSave(flushImmediate: true, force: force);
    return mounted && state != FeedbackSaveStatus.error && !hasPendingChange;
  }

  @override
  void dispose() {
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
