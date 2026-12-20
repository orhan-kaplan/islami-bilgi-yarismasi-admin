import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/save_failure_providers.dart';

import 'save_conflict_server.dart';

void main() {
  test(
    'a stale tab keeps its edit pending across retries without overwriting the first writer',
    () async {
      final server = SaveConflictServer();
      final a = await server.openTab();
      final b = await server.openTab();
      final saveA = a.read(autoSaveControllerProvider.notifier);
      final saveB = b.read(autoSaveControllerProvider.notifier);

      renameFirstLevel(a, 'First edit');
      expect(await saveA.flushPendingSaves(), isTrue);
      renameFirstLevel(a, 'Latest edit');
      expect(
        await saveA.flushPendingSaves(),
        isTrue,
        reason: 'the writer must advance its own saved revision',
      );
      expect(server.files[firstContent], contains('Latest edit'));

      renameFirstLevel(b, 'Local edit');
      for (var attempt = 0; attempt < 2; attempt++) {
        expect(await saveB.flushPendingSaves(), isFalse);
        expect(server.files[firstContent], contains('Latest edit'));
        expect(b.read(saveFailuresProvider)[firstContent]?.statusCode, 412);
        expect(
          b
              .read(contentStateProvider)
              .contentFiles['book_1.json']!
              .single
              .title,
          'Local edit',
        );
        expect(
          b
              .read(savedBaselineProvider)!
              .contentFiles['book_1.json']!
              .single
              .title,
          'Original',
        );
        expect(b.read(isDirtyProvider), isTrue);
        expect(saveB.hasPendingSaves, isTrue);
      }
    },
  );

  test(
    'two tabs creating the same path cannot overwrite the winning upload or catalog',
    () async {
      const name = 'book_2.json';
      const path = 'data/content/$name';
      final server = SaveConflictServer();
      final a = await server.openTab();
      final b = await server.openTab();
      addSecondBook(a, title: 'Winner');
      addSecondBook(b, title: 'Other');
      final source = a
          .read(contentStateProvider)
          .contentFiles['book_1.json']!
          .single;
      a
          .read(contentStateProvider.notifier)
          .addLevel(
            name,
            source.copyWith(id: 2, bookId: 2, title: 'First upload'),
          );
      expect(
        await a.read(autoSaveControllerProvider.notifier).flushPendingSaves(),
        isTrue,
      );
      expect(server.files[path], contains('First upload'));
      server.log.clear();

      expect(
        await b.read(autoSaveControllerProvider.notifier).flushPendingSaves(),
        isFalse,
      );
      expect(server.log, contains('POST $path'));
      expect(b.read(saveFailuresProvider)[path]?.statusCode, 409);
      expect(server.files[path], contains('First upload'));
      expect(server.files[catalog], contains('Winner'));
      expect(b.read(isDirtyProvider), isTrue);
    },
  );

  test(
    'a stale delete cannot erase a content file edited in another tab',
    () async {
      final server = SaveConflictServer();
      final a = await server.openTab();
      final b = await server.openTab();
      renameFirstLevel(a, 'Newer level');
      expect(
        await a.read(autoSaveControllerProvider.notifier).flushPendingSaves(),
        isTrue,
      );

      final edits = b.read(contentStateProvider.notifier);
      edits.deleteLevel('book_1.json', 1);
      expect(edits.deleteBook(1), isTrue);
      expect(
        await b.read(autoSaveControllerProvider.notifier).flushPendingSaves(),
        isFalse,
      );
      expect(b.read(saveFailuresProvider)[firstContent]?.statusCode, 412);
      expect(server.files[firstContent], contains('Newer level'));
      expect(b.read(isDirtyProvider), isTrue);
    },
  );

  test(
    'a core GET without ETag cannot authorize overwriting a newer version',
    () async {
      const path = 'data/series.json';
      final server = SaveConflictServer();
      final intercept = server.intercept!;
      server.intercept = (request) async {
        if (request.method == 'GET' && request.url.path == '/api/files/$path') {
          return http.Response(server.files[path]!, 200);
        }
        return intercept(request);
      };
      final tab = await server.openTab();
      server.seed(
        path,
        server.files[path]!.replaceFirst('Series', 'Server edit'),
      );
      final series = tab.read(contentStateProvider).series.single;
      tab
          .read(contentStateProvider.notifier)
          .updateSeries(series.copyWith(name: 'Local edit'));
      final save = tab.read(autoSaveControllerProvider.notifier);

      expect(await save.flushPendingSaves(), isFalse);
      expect(server.files[path], contains('Server edit'));
      expect(tab.read(contentStateProvider).series.single.name, 'Local edit');
      expect(tab.read(isDirtyProvider), isTrue);
      expect(save.hasPendingSaves, isTrue);
    },
  );

  test(
    'force reload discards a conflicted draft and lets the next edit use the new version',
    () async {
      final server = SaveConflictServer();
      final a = await server.openTab();
      final b = await server.openTab();
      renameFirstLevel(a, 'Remote edit');
      expect(
        await a.read(autoSaveControllerProvider.notifier).flushPendingSaves(),
        isTrue,
      );
      renameFirstLevel(b, 'Conflicted draft');
      final save = b.read(autoSaveControllerProvider.notifier);
      expect(await save.flushPendingSaves(), isFalse);
      expect(b.read(saveFailuresProvider)[firstContent]?.statusCode, 412);
      server.attempts.clear();

      await b.read(autoLoadProvider.notifier).performAutoLoad(force: true);
      expect(b.read(autoLoadProvider), AutoLoadStatus.loaded);
      expect(
        b.read(contentStateProvider).contentFiles['book_1.json']!.single.title,
        'Remote edit',
      );
      expect(b.read(saveFailuresProvider), isEmpty);
      expect(b.read(isDirtyProvider), isFalse);
      expect(save.hasPendingSaves, isFalse);
      expect(await save.flushPendingSaves(), isTrue);
      expect(server.attempts, isEmpty);

      renameFirstLevel(b, 'After reload');
      expect(await save.flushPendingSaves(), isTrue);
      expect(server.files[firstContent], contains('After reload'));
      expect(b.read(isDirtyProvider), isFalse);
    },
  );

  testWidgets(
    'debounced publication waits for the content response and then saves the catalog without a manual flush',
    (tester) async {
      const path = 'data/content/book_2.json';
      final server = SaveConflictServer();
      final tab = await server.openTab();
      final gate = Completer<int>();
      server.beforeWrite = (file) async => file == path ? gate.future : 200;
      try {
        addSecondBook(tab);
        await tester.pump(const Duration(milliseconds: 1999));
        expect(server.attempts, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(server.attempts, contains(path));
        expect(server.attempts, isNot(contains(catalog)));
        expect(server.files[catalog], isNot(contains('book_2.json')));

        gate.complete(200);
        await tester.pump();
        expect(server.files[path], contains('levels'));
        expect(server.files[catalog], contains('book_2.json'));
        expect(tab.read(isDirtyProvider), isFalse);
        expect(
          tab.read(autoSaveControllerProvider.notifier).hasPendingSaves,
          isFalse,
        );
      } finally {
        if (!gate.isCompleted) gate.complete(200);
        await tester.pump();
        tab.dispose();
        await tester.pump(const Duration(seconds: 3));
      }
    },
  );

  test(
    'an edit during a failed force reload still saves in the previously loaded session',
    () async {
      final server = SaveConflictServer();
      final tab = await server.openTab();
      final started = Completer<void>();
      final response = Completer<http.Response>();
      final intercept = server.intercept!;
      server.intercept = (request) async {
        if (request.method == 'GET' &&
            request.url.path == '/api/files/$firstContent') {
          started.complete();
          return response.future;
        }
        return intercept(request);
      };
      final reload = tab
          .read(autoLoadProvider.notifier)
          .performAutoLoad(force: true);
      await started.future;
      renameFirstLevel(tab, 'Edited during reload');
      response.complete(http.Response('{"error":"unavailable"}', 500));
      await reload;
      expect(tab.read(autoLoadProvider), AutoLoadStatus.failed);

      expect(
        await tab.read(autoSaveControllerProvider.notifier).flushPendingSaves(),
        isTrue,
      );
      expect(server.files[firstContent], contains('Edited during reload'));
      expect(tab.read(isDirtyProvider), isFalse);
    },
  );

  test(
    'force reload clears a stale PUT failure even when the response arrives after reload starts',
    () async {
      final server = SaveConflictServer();
      final tab = await server.openTab();
      final save = tab.read(autoSaveControllerProvider.notifier);
      final gate = Completer<int>();
      server.beforeWrite = (path) async =>
          path == firstContent ? gate.future : 200;
      renameFirstLevel(tab, 'Stale draft');
      final write = save.flushPendingSaves();
      await pumpEventQueue();
      expect(server.attempts, contains(firstContent));
      server.seed(
        firstContent,
        server.files[firstContent]!.replaceFirst('Original', 'New remote edit'),
      );

      final reload = tab
          .read(autoLoadProvider.notifier)
          .performAutoLoad(force: true);
      await pumpEventQueue();
      gate.complete(412);
      await write;
      await reload;
      expect(tab.read(autoLoadProvider), AutoLoadStatus.loaded);
      expect(
        tab
            .read(contentStateProvider)
            .contentFiles['book_1.json']!
            .single
            .title,
        'New remote edit',
      );
      expect(tab.read(saveFailuresProvider), isEmpty);
      expect(save.hasPendingSaves, isFalse);
      expect(tab.read(hasUnsavedWorkProvider), isFalse);
    },
  );
}
