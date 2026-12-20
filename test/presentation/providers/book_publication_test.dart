import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/save_failure_providers.dart';

import 'save_conflict_server.dart';

class _OfflineConnection extends StateNotifier<ServerConnectivity>
    implements ServerConnectivityNotifier {
  _OfflineConnection() : super(ServerConnectivity.disconnected);
  void connect() => state = ServerConnectivity.connected;
}

void main() {
  const name = 'book_2.json';
  const content = 'data/content/$name';
  late SaveConflictServer server;
  late ProviderContainer tab;
  late AutoSaveController save;
  late String original;

  setUp(() async {
    server = SaveConflictServer();
    original = server.files[catalog]!;
    tab = await server.openTab();
    save = tab.read(autoSaveControllerProvider.notifier);
  });

  _OfflineConnection importOffline() {
    final connection = _OfflineConnection();

    final imported = tab.read(contentStateProvider);
    tab.dispose();
    tab = ProviderContainer(
      overrides: [
        assetServerClientProvider.overrideWithValue(
          AssetServerClient(client: server.client),
        ),
        serverConnectivityProvider.overrideWith((ref) => connection),
      ],
    );
    addTearDown(tab.dispose);
    save = tab.read(autoSaveControllerProvider.notifier);
    tab.read(autoLoadProvider.notifier).markSessionLoaded();
    tab.read(contentStateProvider.notifier).importContent(imported);
    tab.read(savedBaselineProvider.notifier).state = imported;
    save.queueAllFiles();

    return connection;
  }

  void expectUnpublished() {
    expect(server.attempts, isNot(contains(catalog)));
    expect(server.files[catalog], original);
    expect(tab.read(savedBaselineProvider)!.books, hasLength(1));
    expect(tab.read(isDirtyProvider), isTrue);
  }

  Future<void> expectPublished(Future<bool> result) async {
    expect(await result, isTrue);
    expect(server.files[content], contains('levels'));
    expect(server.files[catalog], contains(name));
    expect(tab.read(isDirtyProvider), isFalse);
    expect(save.hasPendingSaves, isFalse);
  }

  test(
    'reassigning a file to another book via ZIP requires the new content before the catalog',
    () async {
      const file = 'book_1.json';
      final current = tab.read(contentStateProvider);
      final imported = current.copyWith(
        books: [current.books.single.copyWith(id: 2)],
        contentFiles: {
          file: [current.contentFiles[file]!.single.copyWith(bookId: 2)],
        },
      );
      tab.read(contentStateProvider.notifier).importContent(imported);
      save.queueAllFiles();
      server.beforeWrite = (path) async => path == firstContent ? 500 : 200;
      expect(await save.flushPendingSaves(), isFalse);
      expect(tab.read(saveFailuresProvider)[firstContent]?.statusCode, 500);
      expectUnpublished();
      expect(server.json(firstContent)['levels'].single['book_id'], 1);

      server.beforeWrite = null;
      expect(await save.flushPendingSaves(), isTrue);
      expect(jsonDecode(server.files[catalog]!).single['id'], 2);
      expect(server.json(firstContent)['levels'].single['book_id'], 2);
    },
  );

  test(
    'discarding an offline draft before the first ZIP save never deletes an unseen remote file',
    () async {
      final connection = importOffline();
      const remote =
          '{"levels":[{"id":7,"book_id":2,"title":"Remote","category_name":"C","level_order":1,"unlock_score":0,"questions":[]}]}';
      server.seed(content, remote);
      addSecondBook(tab);
      expect(tab.read(contentStateProvider.notifier).deleteBook(2), isTrue);
      expect(tab.read(autoLoadProvider.notifier).loadedFromServer, isFalse);
      connection.connect();

      await save.flushPendingSaves(allFiles: true);
      expect(server.log, isNot(contains('DELETE $content')));
      expect(server.files[content], remote);
    },
  );

  test(
    'a partial ZIP save never authorizes deleting a file the remote catalog still lists',
    () async {
      addSecondBook(tab);
      final remoteCatalog = jsonEncode(tab.read(contentStateProvider).books);
      server.seed(catalog, remoteCatalog);
      server.seed(content, '{"levels":[]}');
      final connection = importOffline();
      connection.connect();
      server.beforeWrite = (path) async => path == catalog ? 500 : 200;

      expect(await save.flushPendingSaves(allFiles: true), isFalse);
      expect(server.writes[content], hasLength(1));
      expect(server.json(content)['levels'], isEmpty);
      expect(tab.read(saveFailuresProvider)[catalog]?.statusCode, 500);
      expect(tab.read(autoLoadProvider.notifier).loadedFromServer, isFalse);

      server.attempts.clear();
      expect(tab.read(contentStateProvider.notifier).deleteBook(2), isTrue);
      expect(await save.flushPendingSaves(allFiles: true), isFalse);
      expect(server.attempts, contains(catalog));
      expect(server.files[catalog], remoteCatalog);
      expect(server.log, isNot(contains('DELETE $content')));
      expect(server.files[content], server.writes[content]!.single);
    },
  );

  test(
    'two saves during the same upload both wait for the failing catalog write',
    () async {
      addSecondBook(tab);
      final upload = Completer<int>();
      final publish = Completer<int>();
      server.beforeWrite = (path) async {
        if (path == content) return upload.future;
        if (path == catalog) return publish.future;
        return 200;
      };

      final finished = <String>[];
      final firstSave = save.flushPendingSaves().whenComplete(
        () => finished.add('first'),
      );
      await pumpEventQueue();
      expect(server.attempts, contains(content));
      final secondSave = save.flushPendingSaves().whenComplete(
        () => finished.add('second'),
      );
      await pumpEventQueue();
      expect(server.attempts, isNot(contains(catalog)));

      upload.complete(200);
      await pumpEventQueue();
      expect(server.attempts, contains(catalog));
      final early = [...finished];
      publish.complete(500);
      final results = await Future.wait([firstSave, secondSave]);
      expect(early, isEmpty, reason: 'Publication was still waiting for HTTP');
      expect(results, [false, false]);
      expect(tab.read(saveFailuresProvider)[catalog]?.statusCode, 500);
      expect(server.files[catalog], original);
      expect(save.hasPendingSaves, isTrue);
    },
  );

  test('books.json waits for the new content write to finish', () async {
    addSecondBook(tab);
    final gate = Completer<int>();
    server.beforeWrite = (path) async => path == content ? gate.future : 200;
    final result = save.flushPendingSaves();
    await pumpEventQueue();
    try {
      expect(server.attempts, contains(content));
      expectUnpublished();
    } finally {
      gate.complete(200);
    }
    await expectPublished(result);
  });

  test(
    'a failed content write keeps the old catalog until retry succeeds',
    () async {
      addSecondBook(tab);
      server.beforeWrite = (path) async => path == content ? 500 : 200;
      expect(await save.flushPendingSaves(), isFalse);
      expect(tab.read(saveFailuresProvider)[content]?.statusCode, 500);
      expectUnpublished();

      server.beforeWrite = null;
      await expectPublished(save.flushPendingSaves());
      expect(tab.read(saveFailuresProvider), isEmpty);
    },
  );

  for (final zipOnly in [false, true]) {
    test(
      'offline ZIP export ${zipOnly ? "after a local import" : "after a server load"} cannot make a missing upload count as published',
      () async {
        addSecondBook(tab);
        final connection = zipOnly ? importOffline() : null;
        // Offline ZIP export advances the dirty indicator without writing to the server.
        tab.read(savedBaselineProvider.notifier).state = tab.read(
          contentStateProvider,
        );
        expect(tab.read(isDirtyProvider), isFalse);
        expect(tab.read(autoLoadProvider.notifier).loadedFromServer, !zipOnly);
        connection?.connect();
        server.beforeWrite = (path) async => path == content ? 500 : 200;
        expect(await save.flushPendingSaves(allFiles: zipOnly), isFalse);
        expect(tab.read(saveFailuresProvider)[content]?.statusCode, 500);
        expect(server.attempts, isNot(contains(catalog)));
        expect(server.files[catalog], original);
        expect(save.hasPendingSaves, isTrue);

        server.beforeWrite = null;
        await expectPublished(save.flushPendingSaves());
      },
    );
  }

  test('invalid new levels block publication until corrected', () async {
    addSecondBook(tab);
    final source = tab
        .read(contentStateProvider)
        .contentFiles['book_1.json']!
        .single;
    final level = source.copyWith(id: 2, bookId: 2, title: '');
    final edits = tab.read(contentStateProvider.notifier);
    edits.addLevel(name, level);
    expect(await save.flushPendingSaves(), isFalse);
    expect(server.attempts, isNot(contains(content)));
    expectUnpublished();

    edits.updateLevel(name, level.copyWith(title: 'Fixed'));
    await expectPublished(save.flushPendingSaves());
    expect(server.files[content], contains('Fixed'));
  });

  test(
    'a second flush after adding a level during upload publishes the latest content and catalog',
    () async {
      addSecondBook(tab);
      final gate = Completer<int>();
      server.beforeWrite = (path) async => path == content ? gate.future : 200;
      final firstSave = save.flushPendingSaves();
      await pumpEventQueue();
      expect(server.attempts, contains(content));
      final level = tab
          .read(contentStateProvider)
          .contentFiles['book_1.json']!
          .single;
      tab
          .read(contentStateProvider.notifier)
          .addLevel(
            name,
            level.copyWith(id: 2, bookId: 2, title: 'Added during upload'),
          );
      final latestSave = save.flushPendingSaves();
      await pumpEventQueue();
      gate.complete(200);
      await firstSave;
      await expectPublished(latestSave);
      expect(server.files[content], contains('Added during upload'));
    },
  );

  for (final remove in [false, true]) {
    test(
      '${remove ? "removing" : "editing"} a book during upload never publishes obsolete metadata or stalls the next flush',
      () async {
        addSecondBook(tab);
        final gate = Completer<int>();
        server.beforeWrite = (path) async =>
            path == content ? gate.future : 200;
        final firstSave = save.flushPendingSaves();
        await pumpEventQueue();
        expect(server.attempts, contains(content));

        final edits = tab.read(contentStateProvider.notifier);
        if (remove) {
          expect(edits.deleteBook(2), isTrue);
        } else {
          final book = tab.read(contentStateProvider).books.last;
          edits.updateBook(book.copyWith(title: 'Changed during upload'));
        }
        final secondSave = save.flushPendingSaves();
        await pumpEventQueue();
        final beforeUpload = [...?server.writes[catalog]];
        gate.complete(200);
        final results = await Future.wait([firstSave, secondSave]);
        expect(results.last, isTrue);
        expect(
          server.writes[catalog] ?? [],
          everyElement(isNot(contains('New book'))),
        );
        expect(beforeUpload, everyElement(isNot(contains(name))));
        if (remove) {
          expect(server.files[catalog], isNot(contains(name)));
          expect(server.files, isNot(contains(content)));
        } else {
          expect(server.files[catalog], contains('Changed during upload'));
          expect(server.files[content], contains('levels'));
        }
        expect(tab.read(isDirtyProvider), isFalse);
        expect(save.hasPendingSaves, isFalse);
      },
    );
  }
}
