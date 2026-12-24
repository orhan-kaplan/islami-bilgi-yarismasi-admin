import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/services/asset_server_client.dart';
import '../../../data/services/file_download_web.dart';
import '../../../data/services/zip_exporter.dart';
import '../../providers/asset_server_providers.dart';
import '../../providers/auto_load_providers.dart';
import '../../providers/auto_save_providers.dart';
import '../../providers/connectivity_providers.dart';
import '../../providers/content_providers.dart';
import '../../providers/dashboard_providers.dart';
import '../../providers/feedback_auto_save_providers.dart';
import '../../providers/feedback_content_providers.dart';
import '../../providers/file_versions_provider.dart';
import '../../providers/game_config_auto_save_providers.dart';
import '../../providers/game_config_providers.dart';
import '../../providers/history_providers.dart';
import '../../providers/id_counters_sync_providers.dart';
import '../../providers/reconnect_gate_provider.dart';
import '../../providers/save_failure_providers.dart';
import '../../screens/explorer/content_explorer_screen.dart';
import '../../screens/explorer/recent_edits.dart';

// Save and export actions shared by the keyboard shortcuts, the dashboard and
// the reconnect dialog. Each entry point used to carry its own copy, and the
// copies drifted apart: Ctrl/Cmd+E moved the saved baseline while connected
// (the dashboard button did not), and both exported sidecars that were never
// loaded.

/// Writes every pending change (quiz content, feedback, game config) to the
/// asset server and completes with whether all of it got there.
///
/// Only then is the session marked as synced: marking it before the writes
/// finished told the reconnect logic the server held this tree even when
/// every write was rejected.
Future<bool> saveAllToServer(WidgetRef ref) async {
  final gate = ref.read(reconnectGateProvider);
  if (gate == ReconnectGate.deciding || gate == ReconnectGate.reloading) {
    return false;
  }
  if (gate == ReconnectGate.dismissed) {
    ref.read(reconnectGateProvider.notifier).state = ReconnectGate.open;
  }
  final versions = ref.read(fileVersionsProvider);
  final contentSave = ref.read(autoSaveControllerProvider.notifier);
  final feedbackSave = ref.read(feedbackAutoSaveProvider.notifier);
  final gameConfigSave = ref.read(gameConfigAutoSaveProvider.notifier);
  final autoLoad = ref.read(autoLoadProvider.notifier);

  final results = await Future.wait([
    // A ZIP-only session has no server baseline. For a loaded session,
    // manual save drains the edit queue without rewriting untouched files.
    contentSave.flushPendingSaves(allFiles: !autoLoad.loadedFromServer),
    feedbackSave.flushPendingSave(force: !versions.tracked('data/feedback.json')),
    gameConfigSave.flushPendingSave(force: !versions.tracked('data/game_config.json')),
  ]);
  final ok = results.every((r) => r);
  if (ok && autoLoad.mounted) autoLoad.markSyncedToServer();
  return ok;
}

enum _UnreadChoice { reload, replace }

/// Makes the pending work safe to write; returns `null` when nothing may be
/// written now, otherwise a note for the save message (usually empty).
///
/// Work started before the content was loaded (server not up yet, or a
/// failed load) knows nothing about the files on the server. Its ids are
/// settled first, then every file it would write is checked before the first
/// one is written, and replacing any of them is left to the author.
Future<String?> _prepareSave(BuildContext context, WidgetRef ref) async {
  final gate = ref.read(reconnectGateProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  void notSaved(String reason) => messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        content: Text('Nothing was saved: $reason'),
      ));
  final before = gate.state;
  if (before == ReconnectGate.deciding || before == ReconnectGate.reloading) {
    notSaved('an earlier save or reload is still running.');
    return null;
  }
  final versions = ref.read(fileVersionsProvider);
  final hasLocalIds = ref.read(contentStateProvider.notifier).hasLocalIds;
  if (!hasLocalIds && _unreadTargets(ref).isEmpty) return '';

  if (hasLocalIds && ref.read(formDraftDirtyProvider)) {
    notSaved('save or discard the open Explorer form first. Items created '
        'while disconnected may need new ids.');
    return null;
  }

  var note = '';
  final Map<String, String> found;
  // Read now: the calling screen may be gone when the ids are settled.
  final history = ref.read(historyProvider.notifier);
  final recentEdits = ref.read(recentEditsProvider.notifier);
  final selection = ref.read(explorerSelectionProvider.notifier);
  // Pauses auto-save on all channels until the author has decided.
  gate.state = ReconnectGate.deciding;
  try {
    final (:moved, :stale) =
        await ref.read(serverIdCountersSyncProvider).settleLocalIds();
    if (stale) {
      // Older snapshots and an open form still carry the previous ids.
      history.clear();
      recentEdits.clear();
      selection.state = null;
      note = moved == 0
          ? ' Undo history cleared: it held ids the server had already used.'
          : ' $moved new item${moved == 1 ? '' : 's'} got a new id because '
              'the server had already used it. Undo history cleared.';
    }
    if (!context.mounted) return null;
    found = await _existing(
        ref.read(assetServerClientProvider), _unreadTargets(ref));
    if (!context.mounted) return null;
  } catch (e) {
    notSaved('the files on the server could not be checked ($e).$note');
    return null;
  } finally {
    if (gate.mounted) gate.state = before;
  }
  if (found.isEmpty) return note;

  gate.state = ReconnectGate.deciding;
  final choice = await showDialog<_UnreadChoice>(
    context: context,
    barrierDismissible: false,
    builder: (dialog) => _UnreadFilesDialog(
      paths: found.keys.toList()..sort(),
      note: note,
      onExport: () => exportZipDownload(context, ref),
    ),
  );
  if (gate.mounted) gate.state = before;
  if (!context.mounted) return null;
  switch (choice) {
    case _UnreadChoice.replace:
      found.forEach(versions.allowReplace);
      return note;
    case _UnreadChoice.reload:
      await reloadAllFromServer(context, ref);
      return null;
    case null:
      notSaved('your work is still only in this browser.');
      return null;
  }
}

List<String> _unreadTargets(WidgetRef ref) {
  final versions = ref.read(fileVersionsProvider);
  return [
    ...ref.read(autoSaveControllerProvider.notifier).unreadTargets(
        allFiles: !ref.read(autoLoadProvider.notifier).loadedFromServer),
    for (final (path, writable) in [
      ('data/feedback.json', feedbackWritableProvider),
      ('data/game_config.json', gameConfigWritableProvider),
    ])
      if (ref.read(writable) && versions.mayHideUnread(path)) path,
  ];
}

/// The versions of those [paths] that exist on the server.
Future<Map<String, String>> _existing(
    AssetServerClient client, List<String> paths) async {
  final found = <String, String>{};
  await Future.wait(paths.map((path) async {
    try {
      final etag = (await client.getFileWithEtag(path)).etag;
      if (etag == null || etag.isEmpty) {
        throw AssetServerException(428, '$path has no ETag');
      }
      found[path] = etag;
    } on AssetServerException catch (e) {
      if (e.statusCode != 404) rethrow;
    }
  }));
  return found;
}

class _UnreadFilesDialog extends StatelessWidget {
  const _UnreadFilesDialog({
    required this.paths,
    required this.note,
    required this.onExport,
  });

  final List<String> paths;
  final String note;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Files Already on the Server'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('The server has these files, but this tab never '
                  'loaded them. Nothing was saved yet.'),
              const SizedBox(height: 12),
              for (final path in paths) Text('• $path'),
              const SizedBox(height: 12),
              const Text('Reload from Server: everything you added in this '
                  'tab is lost. Export a ZIP first to keep a copy.'),
              const SizedBox(height: 8),
              const Text('Replace Server Files: the files above will hold '
                  'only what this tab has. Everything else in them is '
                  'deleted from the server.'),
              if (note.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(note.trim()),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: onExport, child: const Text('Export ZIP')),
        TextButton(
          onPressed: () => Navigator.pop(context, _UnreadChoice.reload),
          child: const Text('Reload from Server'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.pop(context, _UnreadChoice.replace),
          child: const Text('Replace Server Files'),
        ),
      ],
    );
  }
}

/// Replaces the content, feedback and game config of this tab with the files
/// on the server. Auto-save stays paused when any of them fails to load.
Future<void> reloadAllFromServer(BuildContext context, WidgetRef ref) async {
  final gate = ref.read(reconnectGateProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  gate.state = ReconnectGate.reloading;
  messenger.showSnackBar(
    const SnackBar(
      content: Text('Reloading content from server...'),
      duration: Duration(seconds: 2),
    ),
  );
  await Future.wait([
    ref.read(autoLoadProvider.notifier).performAutoLoad(force: true),
    ref.read(feedbackLoadProvider.notifier).performLoad(force: true),
    ref.read(gameConfigLoadProvider.notifier).performLoad(force: true),
  ]);
  if (!context.mounted) return;
  final failed = ref.read(autoLoadProvider) != AutoLoadStatus.loaded ||
      ref.read(feedbackLoadProvider) == FeedbackLoadStatus.failed ||
      ref.read(gameConfigLoadProvider) == GameConfigLoadStatus.failed;
  gate.state = failed ? ReconnectGate.dismissed : ReconnectGate.open;
  if (failed) {
    messenger.showSnackBar(const SnackBar(
      content: Text('Reload incomplete. Auto-save remains paused.'),
    ));
  }
}

/// [saveAllToServer] with snackbars: [startMessage] right away, and on
/// failure the status and server message of every file that did not save.
/// Asks first when it would replace files this tab never loaded.
Future<bool> saveAllToServerWithFeedback(
  BuildContext context,
  WidgetRef ref, {
  String startMessage = 'Saving...',
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final failures = ref.read(saveFailuresProvider.notifier);
  final note = await _prepareSave(context, ref);
  if (note == null || !context.mounted) return false;
  final skipped = ref.read(unwritableSidecarFilesProvider);
  messenger.showSnackBar(SnackBar(
    content: Text(saveSnackBarMessage('$startMessage$note', skipped)),
    duration: Duration(seconds: skipped.isEmpty && note.isEmpty ? 2 : 6),
  ));

  final ok = await saveAllToServer(ref);
  if (ok || !failures.mounted) return ok;

  final reasons = failures.state;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    duration: const Duration(seconds: 10),
    content: Text(reasons.isEmpty
        ? 'Some files were not saved: they have content errors. See the '
            'Validation screen.'
        : 'Save failed — changes are still only in this browser:\n'
            '${describeSaveFailures(reasons)}'),
  ));
  return false;
}

/// Builds the ZIP of the current content and starts the browser download.
///
/// `feedback.json` / `game_config.json` are included only once they were
/// loaded (or imported): before that the state holds placeholders — an empty
/// feedback document that fails validation and blocked every offline export,
/// or the default game config that a later import of the ZIP would write
/// over the real file.
///
/// A ZIP download does not write to the server, so the saved baseline only
/// moves when disconnected (the ZIP is then the save).
void exportZipDownload(BuildContext context, WidgetRef ref) {
  final state = ref.read(contentStateProvider);
  final includeFeedback = ref.read(feedbackWritableProvider);
  final includeGameConfig = ref.read(gameConfigWritableProvider);
  final exporter = ref.read(zipExporterProvider);

  try {
    final zipBytes = exporter.exportZip(
      state,
      feedback: includeFeedback ? ref.read(feedbackContentProvider) : null,
      gameConfig: includeGameConfig ? ref.read(gameConfigProvider) : null,
    );
    downloadFile(zipBytes, 'content_export.zip');

    if (!ref.read(isServerConnectedProvider)) {
      ref.read(savedBaselineProvider.notifier).state = state;
    }

    final notIncluded = [
      if (!includeFeedback) 'feedback.json',
      if (!includeGameConfig) 'game_config.json',
    ];
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(notIncluded.isEmpty
          ? 'Export successful — download started'
          : 'Export successful — download started. Not included (never '
              'loaded): ${notIncluded.join(', ')}'),
    ));
  } on ValidationBlockedExportException catch (e) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Export Blocked'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Export is blocked due to validation errors:'),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: e.errors.length,
                  itemBuilder: (_, index) {
                    final error = e.errors[index];
                    return ListTile(
                      leading: Icon(Icons.error,
                          color: Theme.of(ctx).colorScheme.error),
                      title: Text(error.sourceFile),
                      subtitle: Text(error.message),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  } catch (e) {
    // Non-validation failures used to be swallowed: nothing told the user
    // the download never started.
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Export Failed'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('The ZIP archive could not be created:'),
              const SizedBox(height: 12),
              SelectableText('$e'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
