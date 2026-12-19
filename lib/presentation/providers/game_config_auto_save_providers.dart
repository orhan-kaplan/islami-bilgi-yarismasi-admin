import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/game_config_models.dart';
import '../../data/services/game_config_validator.dart';
import 'asset_server_providers.dart';
import 'connectivity_providers.dart';
import 'save_failure_providers.dart';
import 'game_config_providers.dart';

enum GameConfigSaveStatus { idle, saving, saved, error }

/// Whether the in-memory config may be written to `data/game_config.json`.
///
/// Only once it was read from the server (a 404 counts: there is nothing to
/// overwrite) or imported via [GameConfigLoadNotifier.markLoaded]. Before
/// that, or after a failed read, the state holds [GameConfigState.defaults],
/// and writing it would replace the real file with them.
final gameConfigWritableProvider = Provider<bool>((ref) {
  return ref.watch(gameConfigLoadProvider) == GameConfigLoadStatus.loaded;
});

class GameConfigAutoSaveController extends StateNotifier<GameConfigSaveStatus> {
  GameConfigAutoSaveController(this._ref) : super(GameConfigSaveStatus.idle) {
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

  void _init() {
    final loadStatus = _ref.read(gameConfigLoadProvider);
    if (loadStatus == GameConfigLoadStatus.loaded) {
      _startListening();
      return;
    }

    _ref.listen<GameConfigLoadStatus>(gameConfigLoadProvider, (previous, next) {
      if (next == GameConfigLoadStatus.loaded &&
          previous != GameConfigLoadStatus.loaded) {
        _startListening();
      }
    });
  }

  void _startListening() {
    // A reload leaves and re-enters the ready state; subscribe only once.
    if (_listening) return;
    _listening = true;
    _ref.listen<GameConfigState>(gameConfigProvider, (previous, next) {
      if (previous == null) return;
      _onContentChanged();
    });
  }

  /// Bağlantı yokken de pending işaretlenir; yazma [_saveFile] içinde yine
  /// bağlantıya bakar. Aksi halde bağlantı kopukken yapılan düzenleme hiç
  /// kuyruğa girmiyor, yeniden bağlanınca da kaydedilmiyordu.
  void _onContentChanged() {
    _changeVersion++;
    _hasPendingChange = true;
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

  Future<bool> _saveOnce({bool force = false}) async {
    if (!mounted) return false;
    if (!_ref.read(gameConfigWritableProvider)) return false;
    if (!_ref.read(isServerConnectedProvider)) return false;
    if (!force && !hasPendingChange) return false;

    final targetVersion = _changeVersion;
    final contentState = _ref.read(gameConfigProvider);

    final errors = validateGameConfigData(contentState);
    if (errors.isNotEmpty) {
      _hasPendingChange = true;
      if (mounted) {
        state = GameConfigSaveStatus.error;
      }
      return false;
    }

    if (mounted) {
      state = GameConfigSaveStatus.saving;
    }

    try {
      final client = _ref.read(assetServerClientProvider);
      final jsonString =
          const JsonEncoder.withIndent('  ').convert(contentState.toJson());
      final bytes = Uint8List.fromList(utf8.encode(jsonString));

      await client.putFile('data/game_config.json', bytes);
      clearSaveFailure(_ref, 'data/game_config.json');

      _savedVersion = targetVersion;
      _hasPendingChange = _changeVersion != _savedVersion;

      if (_hasPendingChange) {
        return _debounceTimer == null;
      }

      if (mounted) {
        state = GameConfigSaveStatus.saved;
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted &&
              state == GameConfigSaveStatus.saved &&
              !hasPendingChange) {
            state = GameConfigSaveStatus.idle;
          }
        });
      }
      return false;
    } catch (e) {
      _hasPendingChange = true;
      if (mounted) recordSaveFailure(_ref, 'data/game_config.json', e);
      if (mounted) {
        state = GameConfigSaveStatus.error;
      }
      return false;
    }
  }

  /// Flushes a pending debounced save now, serialized behind any in-flight
  /// write. Completes with whether the file is now saved — `true` as well when there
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
    if (!_ref.read(gameConfigWritableProvider)) return true;
    if (!_ref.read(isServerConnectedProvider)) return false;

    await _runSerializedSave(flushImmediate: true, force: force);
    return mounted && state != GameConfigSaveStatus.error && !hasPendingChange;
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

final gameConfigAutoSaveProvider =
    StateNotifierProvider<GameConfigAutoSaveController, GameConfigSaveStatus>(
  (ref) => GameConfigAutoSaveController(ref),
);

/// Convenience provider exposing just the game config save status.
final gameConfigSaveStatusProvider = Provider<GameConfigSaveStatus>((ref) {
  return ref.watch(gameConfigAutoSaveProvider);
});
