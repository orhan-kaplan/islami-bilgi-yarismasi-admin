import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/asset_server_client.dart';

/// Why the last write of one file failed.
///
/// The failure reason used to be discarded, so the only hint was a red dot
/// telling the user to "check the Validation screen" even when the server
/// had refused the write (read-only file, a directory in the way, ...).
class SaveFailure {
  const SaveFailure({this.statusCode, required this.message});

  /// Builds a failure from whatever the write threw.
  factory SaveFailure.from(Object error) {
    if (error is AssetServerException) {
      if (error.statusCode == 412) {
        return const SaveFailure(
          statusCode: 412,
          message: 'File changed on the server. Keep a copy of your edits, '
              'then reload and reapply them.',
        );
      }
      return SaveFailure(statusCode: error.statusCode, message: error.message);
    }
    if (error is TimeoutException) {
      return const SaveFailure(message: 'The asset server did not answer in '
          'time');
    }
    return SaveFailure(message: '$error');
  }

  /// HTTP status of the rejected request; `null` for network errors.
  final int? statusCode;
  final String message;

  /// Statuses that repeating the same write cannot fix: 403 (refused path or
  /// origin), 409 (a directory or an existing file in the way), 412 (stale
  /// version), 415 (refused file type). Retry only on a new edit to this
  /// file or on manual save.
  static const permanentStatusCodes = {403, 409, 412, 415};

  bool get isPermanent =>
      statusCode != null && permanentStatusCodes.contains(statusCode);

  /// `403 Target is read-only`, or just the message without a status.
  String describe() => statusCode == null ? message : '$statusCode $message';

  @override
  bool operator ==(Object other) =>
      other is SaveFailure &&
      other.statusCode == statusCode &&
      other.message == message;

  @override
  int get hashCode => Object.hash(statusCode, message);
}

/// Last write failure per API path, for every auto-save channel. An entry is
/// removed as soon as that path is written successfully.
final saveFailuresProvider =
    StateProvider<Map<String, SaveFailure>>((ref) => const {});

/// Records [error] as the last failure of [apiPath].
SaveFailure recordSaveFailure(Ref ref, String apiPath, Object error) {
  final failure = SaveFailure.from(error);
  final notifier = ref.read(saveFailuresProvider.notifier);
  if (notifier.state[apiPath] != failure) {
    notifier.state = {...notifier.state, apiPath: failure};
  }
  return failure;
}

/// Forgets the failure of [apiPath] after a successful write.
void clearSaveFailure(Ref ref, String apiPath) {
  final notifier = ref.read(saveFailuresProvider.notifier);
  if (!notifier.state.containsKey(apiPath)) return;
  notifier.state = {
    for (final e in notifier.state.entries)
      if (e.key != apiPath) e.key: e.value,
  };
}

/// One line per failed file, e.g. `data/series.json: 403 Target is read-only`.
String describeSaveFailures(Map<String, SaveFailure> failures) {
  final paths = failures.keys.toList()..sort();
  return [for (final p in paths) '$p: ${failures[p]!.describe()}'].join('\n');
}
