import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/services/file_download_web.dart';
import '../../../data/services/zip_exporter.dart';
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
import '../../providers/reconnect_gate_provider.dart';
import '../../providers/save_failure_providers.dart';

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

/// [saveAllToServer] with snackbars: [startMessage] right away, and on
/// failure the status and server message of every file that did not save.
Future<bool> saveAllToServerWithFeedback(
  BuildContext context,
  WidgetRef ref, {
  String startMessage = 'Saving...',
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final failures = ref.read(saveFailuresProvider.notifier);
  final skipped = ref.read(unwritableSidecarFilesProvider);
  messenger.showSnackBar(SnackBar(
    content: Text(saveSnackBarMessage(startMessage, skipped)),
    duration: Duration(seconds: skipped.isEmpty ? 2 : 6),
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
