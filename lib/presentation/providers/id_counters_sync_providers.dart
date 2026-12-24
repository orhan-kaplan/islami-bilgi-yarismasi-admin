import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/content_state.dart';
import '../../data/models/id_counters.dart';

import '../../data/services/asset_server_client.dart';
import '../../data/services/json_parser.dart';
import '../../data/services/json_serializer.dart';
import 'asset_server_providers.dart';
import 'connectivity_providers.dart';
import 'content_providers.dart';
import 'file_versions_provider.dart';

/// Server path of the id counters file.
const String idCountersApiPath = 'data/id_counters.json';

/// Keeps the in-memory id counters at or above `data/id_counters.json` on the
/// server, writes that file without ever lowering it, and reserves new ids on
/// it so two sessions never commit the same id.
///
/// A session that was not GET-loaded (ZIP import, or local content kept on
/// the first connect) starts with counters derived from its own content, and
/// a second tab or another admin session may raise the server counters at any
/// time. Writing stale counters back would let ids be issued a second time,
/// so:
///
/// * On every transition to connected while content exists, the server
///   counters are merged (field-wise max) right away.
/// * A merge is considered fresh for [freshness]; concurrent merges share one
///   GET.
/// * Every write is conditional: `If-Match` with the ETag of the last read,
///   or a create (POST, 409 when the file exists) when the last read was a
///   404. A 412 or 409 means another writer got there first; the file is read
///   again, max-merged into the state and the write retried, so the counters
///   on the server never go down.
/// * New ids are reserved, not just computed: [reserveNextQuestionId] and its
///   siblings write the raised counter conditionally and only return the id
///   once that write succeeded. Two sessions racing for the same id cannot
///   both succeed, so the loser retries with the next one. The id is then
///   accepted by the matching `ContentNotifier.add*` even though it no longer
///   sits above the (raised) local counter.
///
/// Callers reserve only while connected; offline (ZIP mode) the local
/// counters are the only ones there are. An existing counter file must
/// have a version before this session may raise it.
class ServerIdCountersSync {
  ServerIdCountersSync(this._ref) {
    _ref.listen<ServerConnectivity>(
      serverConnectivityProvider,
      (previous, next) {
        if (next != ServerConnectivity.connected) {
          // The next connection may be to a server whose counters moved on.
          _epoch++;
          // A GET started before the drop must not be shared after the
          // reconnect: it can no longer mark anything merged (epoch), so
          // the reconnect starts its own.
          _fetching = null;
          _mergedAt = null;
          _etag = null;
          _fileExists = null;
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

  /// How long a successful merge counts as current.
  static const Duration freshness = Duration(seconds: 10);

  /// Conditional-write attempts before giving up on a busy file.
  static const int _maxWriteAttempts = 6;

  /// The GET in flight; every caller of [ensureMerged] shares it.
  Future<bool>? _fetching;
  DateTime? _mergedAt;

  /// Bumped on disconnect so a GET started before it cannot mark the
  /// counters of the next connection as merged.
  int _epoch = 0;

  /// ETag of the server file as last read or written; `null` when the server
  /// has no file (404) or sent no ETag.
  String? _etag;

  /// The counters as last read, before this session's own were merged in.
  IdCounters _onServer = IdCounters.zero;

  /// Whether the last read found the file; `null` before the first read.
  bool? _fileExists;

  /// Writes and reservations of this session run one at a time, so they do
  /// not make each other fail the ETag check.
  Future<void> _queue = Future<void>.value();

  /// Merges the server counters into [contentStateProvider] unless a merge
  /// succeeded within [freshness] (or [force]); returns whether
  /// [idCountersApiPath] may be written now. A GET already in flight is
  /// shared by every caller, forced or not.
  Future<bool> ensureMerged({bool force = false}) {
    final inFlight = _fetching;
    if (inFlight != null) return inFlight;
    final mergedAt = _mergedAt;
    if (!force &&
        mergedAt != null &&
        DateTime.now().difference(mergedAt) <= freshness) {
      return Future<bool>.value(true);
    }
    late final Future<bool> fetch;
    fetch = _fetchAndMerge().whenComplete(() {
      if (identical(_fetching, fetch)) _fetching = null;
    });
    return _fetching = fetch;
  }

  /// Re-reads the server counters when the last merge is older than
  /// [freshness]. Errors are ignored: a write still merges first.
  void refreshIfStale() {
    if (!_ref.read(isServerConnectedProvider)) return;
    unawaited(ensureMerged());
  }

  Future<bool> _fetchAndMerge() async {
    final epoch = _epoch;
    try {
      final result = await _ref
          .read(assetServerClientProvider)
          .getFileWithEtag(idCountersApiPath);
      final server = JsonParser().parseIdCounters(result.body);
      if (epoch != _epoch) return false;
      _ref.read(contentStateProvider.notifier).mergeIdCounters(server);
      _onServer = server;
      _etag = result.etag;
      _fileExists = true;
      _mergedAt = DateTime.now();
      return true;
    } on AssetServerException catch (e) {
      if (e.statusCode == 404 && epoch == _epoch) {
        _onServer = IdCounters.zero;
        _etag = null;
        _fileExists = false;
        _mergedAt = DateTime.now();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Writes the current counters to [idCountersApiPath] and returns the
  /// counters written.
  ///
  /// Throws [IdCountersSyncException] when the server counters cannot be read
  /// (nothing is written), and rethrows any write failure other than a
  /// conflict (412/409).
  Future<IdCounters> writeCounters() => _serialized(() async {
        for (var attempt = 0; attempt < _maxWriteAttempts; attempt++) {
          await _mergeOrThrow(force: attempt > 0);
          final counters = _ref.read(contentStateProvider).idCounters;
          if (await _tryWrite(counters)) return counters;
        }
        throw _busy();
      });

  /// Reserves the next question id on the server and returns it.
  Future<int> reserveNextQuestionId() => reserveIds(IdKind.question);

  /// Reserves the next level id on the server and returns it.
  Future<int> reserveNextLevelId() => reserveIds(IdKind.level);

  /// Reserves the next book id on the server and returns it.
  Future<int> reserveNextBookId() => reserveIds(IdKind.book);

  /// Reserves the next series id on the server and returns it.
  Future<int> reserveNextSeriesId() => reserveIds(IdKind.series);

  /// Reserves [count] consecutive ids of [kind] on the server and returns the
  /// first one.
  ///
  /// The counter for [kind] is raised to the last reserved id and written
  /// conditionally; on a conflict the file is read again and the next free
  /// range tried. On success the local counters are raised and the ids are
  /// accepted by `ContentNotifier` (see `acceptReservedIds`).
  ///
  /// Throws [IdCountersSyncException] when the server counters cannot be
  /// read, and [AssetServerException] when the write fails.
  Future<int> reserveIds(IdKind kind, {int count = 1}) {
    if (count < 1) throw ArgumentError.value(count, 'count', 'must be >= 1');
    return _serialized(() async {
      final notifier = _ref.read(contentStateProvider.notifier);
      for (var attempt = 0; attempt < _maxWriteAttempts; attempt++) {
        await _mergeOrThrow(force: attempt > 0);
        final first = notifier.nextIdFor(kind);
        final raised = _ref
            .read(contentStateProvider)
            .idCounters
            .atLeast(IdCounters.only(kind, first + count - 1));
        if (!await _tryWrite(raised)) continue;
        // A local add may have issued an id of this range while the write
        // was in flight; then take the next range (the written counters
        // still hold). The counter alone cannot tell: a refresh merging this
        // very write raises it too, which must not waste the reservation.
        final taken = [
          for (var id = first; id < first + count; id++)
            if (notifier.isIdInUse(kind, id)) id,
        ];
        if (taken.isNotEmpty) continue;
        notifier.acceptReservedIds(kind, first, count);
        return first;
      }
      throw _busy();
    });
  }

  /// Reserves the ids this session issued while disconnected, and gives new
  /// ones to those the server had already used. Run it before the work is
  /// saved.
  ///
  /// `moved` is the number of renumbered items. `stale` means older snapshots
  /// must be dropped: even an item that was deleted or undone still carries
  /// an id there that belongs to something else on the server.
  ///
  /// Throws like [reserveIds]; nothing is renumbered then.
  Future<({int moved, bool stale})> settleLocalIds() {
    final notifier = _ref.read(contentStateProvider.notifier);
    return _serialized(() async {
      if (!notifier.hasLocalIds) return (moved: 0, stale: false);
      final unread = await _unreadIds();
      for (var attempt = 0; attempt < _maxWriteAttempts; attempt++) {
        await _mergeOrThrow(force: true);
        final moves = notifier.planLocalIds(_onServer.atLeast(unread));
        if (!await _tryWrite(_ref.read(contentStateProvider).idCounters)) {
          continue;
        }
        return (
          moved: notifier.settleLocalIds(moves),
          stale: moves.values.any((ids) => ids.isNotEmpty),
        );
      }
      throw _busy();
    });
  }

  /// Highest ids in the server's content when this tab never loaded it. The
  /// counters normally cover them, unless their file is missing or outdated.
  Future<IdCounters> _unreadIds() async {
    if (_ref.read(fileVersionsProvider).tracked('data/series.json')) {
      return IdCounters.zero;
    }
    final client = _ref.read(assetServerClientProvider);
    final parser = JsonParser();
    Future<List<T>> read<T>(
        String path, List<T> Function(String) parse) async {
      final String body;
      try {
        body = await client.getFileAsString(path);
      } on AssetServerException catch (e) {
        if (e.statusCode == 404) return const [];
        rethrow;
      }
      try {
        return parse(body);
      } catch (_) {
        // A broken file must not keep the rest of the work from being saved.
        return const [];
      }
    }

    final names = await client.listContentFiles();
    final (series, books, levels) = await (
      read('data/series.json', parser.parseSeries),
      read('data/books.json', parser.parseBooks),
      Future.wait([
        for (final name in names)
          read('data/content/$name', parser.parseContentFile),
      ]),
    ).wait;
    return ContentState(
      series: series,
      books: books,
      contentFiles: {
        for (var i = 0; i < names.length; i++) names[i]: levels[i],
      },
      rewards: const [],
      hadiths: const [],
    ).usedIds;
  }

  Future<void> _mergeOrThrow({required bool force}) async {
    if (!await ensureMerged(force: force)) {
      throw const IdCountersSyncException(
        'Could not read the server id counters; not written so they '
        'cannot be lowered',
      );
    }
  }

  /// One conditional write of [counters]; false on a conflict (412/409),
  /// after which the caller re-reads and retries.
  Future<bool> _tryWrite(IdCounters counters) async {
    final client = _ref.read(assetServerClientProvider);
    final bytes = Uint8List.fromList(
        utf8.encode(JsonSerializer().serializeIdCounters(counters)));
    try {
      final String? newEtag;
      if (_fileExists == false) {
        // POST fails with 409 when another writer created the file since
        // our 404; an unconditional PUT would overwrite its counters.
        newEtag = await client.createFile(idCountersApiPath, bytes);
      } else {
        if (_etag == null || _etag!.isEmpty) {
          _mergedAt = null;
          throw const IdCountersSyncException(
            'Cannot update id_counters.json without its ETag. Reload and retry.',
          );
        }
        newEtag =
            await client.putFile(idCountersApiPath, bytes, ifMatch: _etag);
      }
      _etag = newEtag;
      _fileExists = true;
      if (newEtag == null) {
        // No ETag to build on: the next write must read the file first.
        _mergedAt = null;
      }
      return true;
    } on AssetServerException catch (e) {
      if (e.statusCode == 412 || e.statusCode == 409) {
        _mergedAt = null;
        return false;
      }
      rethrow;
    }
  }

  AssetServerException _busy() => AssetServerException(
        412,
        'id_counters.json kept changing on the server; try saving again',
      );

  Future<T> _serialized<T>(Future<T> Function() body) {
    final result = _queue.then((_) => body());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

/// The server id counters could not be read, so they were not written.
class IdCountersSyncException implements Exception {
  const IdCountersSyncException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Kept alive by [AutoSaveController], which reads it on creation.
final serverIdCountersSyncProvider = Provider<ServerIdCountersSync>(
  (ref) => ServerIdCountersSync(ref),
);
