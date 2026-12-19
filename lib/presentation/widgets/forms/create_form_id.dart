import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/id_counters.dart';
import '../../providers/connectivity_providers.dart';
import '../../providers/content_providers.dart';
import '../../providers/id_counters_sync_providers.dart';

/// The id a create form shows, names uploads after (`level_<id>.webp`,
/// `images/book_<id>/`) and saves under: always the same number.
///
/// * Offline (ZIP mode) the form shows the next local id and follows the
///   counters as they rise (another form saved, an undo, a merge), so the
///   id on screen is the one [claimCreateId] returns at save time.
/// * Connected, the id is reserved on the server the first time something
///   durable needs it (an upload or the save), via
///   [ServerIdCountersSync.reserveIds]. From then on the form shows and uses
///   the reserved id. Before that it shows the next local id as a preview;
///   a reservation may land above it when another session took that one.
///
/// A reserved id the form never saves stays unused; ids are permanent, so a
/// gap is harmless.
mixin CreateFormId<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  /// The entity this form creates.
  IdKind get createIdKind;

  /// True while the form creates a new record (no model to edit).
  bool get isCreating;

  /// The read-only id field.
  TextEditingController get createIdController;

  /// Called when the id shown in create mode changes from [from] to [to]
  /// (e.g. to move a `book_<id>.json` default along).
  void onCreateIdChanged(int from, int to) {}

  int? _reservedId;
  Future<int?>? _reserving;
  bool _saving = false;

  /// True while a save started by [guardedSave] runs; the submit button is
  /// disabled meanwhile.
  bool get isSaving => _saving;

  /// Runs [save] unless a save is already running, so a double click or
  /// Enter-then-click creates one record, not two (the second would find
  /// the claimed id in use and get an unreserved fresh one).
  Future<void> guardedSave(Future<void> Function() save) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await save();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Starts following the counters; call from `initState` after the id
  /// controller exists.
  void initCreateFormId() {
    if (!isCreating) return;
    createIdController.text = '${_previewId()}';
    ref.listenManual<IdCounters>(
      contentStateProvider.select((s) => s.idCounters),
      (_, _) {
        if (_reservedId == null && isCreating) _show(_previewId());
      },
    );
  }

  int _previewId() =>
      ref.read(contentStateProvider.notifier).nextIdFor(createIdKind);

  void _show(int id) {
    final previous = int.tryParse(createIdController.text);
    if (previous == id) return;
    createIdController.text = '$id';
    if (previous != null) onCreateIdChanged(previous, id);
    if (mounted) setState(() {});
  }

  /// The id to save the new record (or name an upload) under, or `null`
  /// when the server could not reserve one (a snackbar says so).
  ///
  /// Connected, a reservation already used by a save is not handed out
  /// again: the next save of this form reserves a new id, so no id is
  /// committed without a reservation.
  Future<int?> claimCreateId() {
    final reserved = _reservedId;
    if (reserved != null &&
        ref
            .read(contentStateProvider.notifier)
            .holdsReservation(createIdKind, reserved)) {
      return Future<int?>.value(reserved);
    }
    _reservedId = null;
    if (!ref.read(isServerConnectedProvider)) {
      final id = _previewId();
      _show(id);
      return Future<int?>.value(id);
    }
    return _reserving ??= _reserve().whenComplete(() => _reserving = null);
  }

  Future<int?> _reserve() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final id = await ref
          .read(serverIdCountersSyncProvider)
          .reserveIds(createIdKind);
      _reservedId = id;
      if (mounted) _show(id);
      return id;
    } catch (e) {
      messenger?.showSnackBar(SnackBar(
        content: Text('Could not reserve a new id on the asset server: $e'),
      ));
      return null;
    }
  }
}

/// For creates without an id field (questions, bulk add): the first of
/// [count] consecutive ids of [kind] reserved on the server while connected,
/// or `null` offline, where the add* method assigns from the local counters.
///
/// Throws like [ServerIdCountersSync.reserveIds] when the reservation fails;
/// nothing should be committed then.
Future<int?> reserveCreateIds(WidgetRef ref, IdKind kind, {int count = 1}) {
  if (!ref.read(isServerConnectedProvider)) return Future<int?>.value();
  return ref
      .read(serverIdCountersSyncProvider)
      .reserveIds(kind, count: count);
}
