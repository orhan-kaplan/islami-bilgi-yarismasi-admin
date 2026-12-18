import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/asset_server_client.dart';
import '../../data/services/json_parser.dart';
import 'asset_server_providers.dart';
import 'connectivity_providers.dart';
import 'content_providers.dart';

/// Server path of the id counters file.
const String idCountersApiPath = 'data/id_counters.json';

/// Folds the server's `data/id_counters.json` into the in-memory counters
/// once per connection, before anything writes that file.
///
/// A session that was not GET-loaded (ZIP import, or local content kept on
/// the first connect) starts with counters derived from its own content, which
/// can be lower than what the server recorded for deleted items. Writing those
/// back would let ids be issued a second time, so:
///
/// * On every transition to connected while content exists, the merge starts
///   right away, so ids issued from then on already sit above the server's.
/// * Every write of [idCountersApiPath] awaits [ensureMerged] first and is
///   skipped when it returns false. The merge future is shared, so a debounced
///   save and a Ctrl/Cmd+S flush racing each other both wait for the same GET
///   and both write the merged value.
///
/// A 404 means the server has no counters yet, so local values are safe to
/// write. Any other failure (network, 5xx, malformed JSON) returns false and
/// is retried by the next write; the caller keeps the file pending.
class ServerIdCountersSync {
  ServerIdCountersSync(this._ref) {
    _ref.listen<ServerConnectivity>(
      serverConnectivityProvider,
      (previous, next) {
        if (next != ServerConnectivity.connected) {
          // The next connection may be to a server whose counters moved on.
          _merge = null;
          return;
        }
        if (previous != ServerConnectivity.connected &&
            _ref.read(contentStateProvider).hasAnyContent) {
          ensureMerged();
        }
      },
      fireImmediately: true,
    );
  }

  final Ref _ref;

  /// The merge for the current connection: in flight, or completed with true.
  Future<bool>? _merge;

  /// Merges the server counters into [contentStateProvider] if that has not
  /// happened on this connection yet; returns whether [idCountersApiPath] may
  /// be written now.
  Future<bool> ensureMerged() async {
    final merge = _merge ??= _fetchAndMerge();
    final ok = await merge;
    if (!ok && identical(_merge, merge)) {
      _merge = null;
    }
    return ok;
  }

  Future<bool> _fetchAndMerge() async {
    try {
      final json = await _ref
          .read(assetServerClientProvider)
          .getFileAsString(idCountersApiPath);
      final server = JsonParser().parseIdCounters(json);
      _ref.read(contentStateProvider.notifier).mergeIdCounters(server);
      return true;
    } on AssetServerException catch (e) {
      return e.statusCode == 404;
    } catch (_) {
      return false;
    }
  }
}

/// Kept alive by [AutoSaveController], which reads it on creation.
final serverIdCountersSyncProvider = Provider<ServerIdCountersSync>(
  (ref) => ServerIdCountersSync(ref),
);
