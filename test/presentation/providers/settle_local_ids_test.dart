import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/reward_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/file_versions_provider.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/id_counters_sync_providers.dart';

import '../../helpers/fake_asset_server.dart';
import 'save_conflict_server.dart';

// Ids issued while disconnected come from the local counters alone. Before
// the work is saved, those the server already used are replaced.

const _counters = 'data/id_counters.json';
const _q = QuestionModel(
  questionText: 'q',
  optionA: 'a',
  optionB: 'b',
  optionC: 'c',
  optionD: 'd',
  correctOption: 'A',
  type: 'multiple_choice',
);

/// One series, book, level, question and reward created without a server.
void _createAll(ProviderContainer tab) {
  final notifier = tab.read(contentStateProvider.notifier);
  final series = notifier.addSeries(const SeriesModel(
    id: 0,
    name: 'S',
    sortOrder: 1,
    isLocked: false,
    iconEmoji: 'A',
  ));
  final id = notifier.nextBookId;
  final book = notifier.addBook(BookModel(
    id: id,
    title: 'B',
    description: 'D',
    assetImage: 'assets/images/x.webp',
    bookOrder: 1,
    seriesId: series,
    contentFile: 'book_$id.json',
  ));
  final level = notifier.addLevel(
    'book_$id.json',
    LevelModel(
      id: 0,
      bookId: book,
      categoryName: 'C',
      levelOrder: 1,
      title: 'L',
      unlockScore: 0,
      questions: const [],
    ),
  );
  notifier.addQuestion('book_$id.json', level, _q);
  notifier.addReward(RewardModel(
    title: 'R',
    description: 'D',
    assetImage: 'assets/images/x.webp',
    unlockBookId: book,
  ));
}

void main() {
  ProviderContainer open(FakeAssetServer server) {
    final tab = ProviderContainer(overrides: [
      assetServerClientProvider
          .overrideWithValue(AssetServerClient(client: server.client)),
    ]);
    addTearDown(tab.dispose);
    return tab;
  }

  Future<int> settle(ProviderContainer tab) async =>
      (await tab.read(serverIdCountersSyncProvider).settleLocalIds()).moved;

  void expectConsistent(
      ContentState s, int series, int book, int level, int question) {
    expect(s.series.single.id, series);
    expect(s.books.single.id, book);
    expect(s.books.single.seriesId, series);
    expect(s.books.single.contentFile, 'book_$book.json');
    expect(s.contentFiles.keys, ['book_$book.json']);
    final l = s.contentFiles.values.single.single;
    expect((l.id, l.bookId, l.questions.single.id), (level, book, question));
    expect(s.rewards.single.unlockBookId, book);
  }

  test('renumbers what the server used, references and file name included',
      () async {
    final server = FakeAssetServer()
      ..seed(
          _counters,
          '{"last_series_id":4,"last_book_id":3,'
          '"last_level_id":20,"last_question_id":189}');
    final tab = open(server);
    _createAll(tab);
    expectConsistent(tab.read(contentStateProvider), 1, 1, 1, 1);

    expect(await settle(tab), 4);
    expectConsistent(tab.read(contentStateProvider), 5, 4, 21, 190);
    expect(server.json(_counters), {
      'last_series_id': 5,
      'last_book_id': 4,
      'last_level_id': 21,
      'last_question_id': 190,
    });
    expect(await settle(tab), 0, reason: 'settled ids never move again');
  });

  test('uses the ids in the files when the counters file is missing',
      () async {
    final server = SaveConflictServer()..files.remove(_counters);
    server.seed(firstContent, server.files[firstContent]!.replaceFirst(
        '"id":1', '"id":7'));
    final tab = open(server);
    _createAll(tab);
    expect(await settle(tab), 3);
    expectConsistent(tab.read(contentStateProvider), 2, 2, 8, 1);
  });

  test('a server without a content folder has no ids there', () async {
    final server = FakeAssetServer()..seed(_counters, '{"last_series_id":4}');
    final client = AssetServerClient(client: server.client);
    await expectLater(client.listDirectory('data/content'),
        throwsA(isA<AssetServerException>()), reason: 'as the real server');
    final tab = open(server);
    _createAll(tab);
    expect(await settle(tab), 1);
    expect(tab.read(contentStateProvider).series.single.id, 5);
  });

  test('keeps ids the server has not used and records them', () async {
    final server = SaveConflictServer();
    final tab = await server.openTab();
    tab.read(contentStateProvider.notifier).addQuestion('book_1.json', 1, _q);
    final before = tab.read(contentStateProvider);
    expect(await settle(tab), 0);
    expect(tab.read(contentStateProvider), before);
    expect(server.json(_counters)['last_question_id'], 1);
  });

  test('two tabs that created a question offline end up with two ids',
      () async {
    final server = SaveConflictServer();
    final tabs = [await server.openTab(), await server.openTab()];
    int id(ProviderContainer tab) => tab
        .read(contentStateProvider)
        .contentFiles['book_1.json']!
        .single
        .questions
        .single
        .id!;
    for (final tab in tabs) {
      tab.read(contentStateProvider.notifier).addQuestion('book_1.json', 1, _q);
      expect(id(tab), 1);
    }
    await Future.wait(tabs.map(settle));
    expect(tabs.map(id), unorderedEquals([1, 2]));
  });

  test('ids of an import stay, those it left to the panel are settled',
      () async {
    final server = FakeAssetServer()
      ..seed(_counters, '{"last_series_id":4,"last_question_id":9}');
    final tab = open(server);
    final imported = ContentState.empty().copyWith(
      series: const [
        SeriesModel(
            id: 1, name: 'S', sortOrder: 1, isLocked: false, iconEmoji: 'A'),
      ],
      contentFiles: const {
        'book_1.json': [
          LevelModel(
            id: 1,
            bookId: 1,
            categoryName: 'C',
            levelOrder: 1,
            title: 'L',
            unlockScore: 0,
            questions: [_q],
          ),
        ],
      },
    );
    tab.read(contentStateProvider.notifier)
      ..importContent(imported)
      ..forgetLocalIds(imported);
    expect(await settle(tab), 1);
    final s = tab.read(contentStateProvider);
    expect(s.series.single.id, 1);
    expect(s.contentFiles['book_1.json']!.single.id, 1);
    expect(s.contentFiles['book_1.json']!.single.questions.single.id, 10);
  });

  test('changes nothing when the counters cannot be read', () async {
    final server = FakeAssetServer()..seed(_counters, '{broken');
    final tab = open(server);
    _createAll(tab);
    await expectLater(settle(tab), throwsA(isA<IdCountersSyncException>()));
    expectConsistent(tab.read(contentStateProvider), 1, 1, 1, 1);
    expect(server.files[_counters], '{broken');
  });

  group('FileVersions.write of a file this tab never read', () {
    final bytes = Uint8List.fromList(utf8.encode('[]'));
    const path = 'data/hadiths.json';

    test('creates it, and never replaces an existing one', () async {
      final server = FakeAssetServer()..seed(path, '["old"]');
      final client = AssetServerClient(client: server.client);
      final versions = FileVersions();
      await versions.write(client, 'data/series.json', bytes);
      expect(server.files['data/series.json'], '[]');
      for (var i = 0; i < 2; i++) {
        await expectLater(
            versions.write(client, path, bytes),
            throwsA(isA<AssetServerException>()
                .having((e) => e.statusCode, 'status', 409)));
      }
      expect(server.files[path], '["old"]');
      expect(server.log, isNot(contains('PUT $path')));
    });

    test('replaces only the version the author agreed to', () async {
      final server = FakeAssetServer()..seed(path, '["old"]');
      final client = AssetServerClient(client: server.client);
      final versions = FileVersions()..allowReplace(path, server.etagOf(path));
      server.seed(path, '["newer"]');
      await expectLater(
          versions.write(client, path, bytes),
          throwsA(isA<AssetServerException>()
              .having((e) => e.statusCode, 'status', 412)));
      expect(versions.mayHideUnread(path), isTrue);
      versions.allowReplace(path, server.etagOf(path));
      await versions.write(client, path, bytes);
      expect(server.files[path], '[]');
      expect(versions.mayHideUnread(path), isFalse);
    });

    test('an import that lost the path to another tab must be asked about',
        () async {
      final server = FakeAssetServer();
      final client = AssetServerClient(client: server.client);
      for (final (path, versions) in [
        (firstContent, FileVersions()..replaceCatalog({})),
        ('data/feedback.json', FileVersions()..missing('data/feedback.json')),
      ]) {
        server.seed(path, '"theirs"');
        versions.allowReplace(path);
        for (var i = 0; i < 2; i++) {
          await expectLater(
              versions.write(client, path, bytes),
              throwsA(isA<AssetServerException>()
                  .having((e) => e.statusCode, 'status', 409)));
          expect(versions.mayHideUnread(path), isTrue);
        }
        expect(server.files[path], '"theirs"');
      }
    });

    test('a free path taken by another tab can be asked about', () async {
      final server = FakeAssetServer()..seed(firstContent, '{"levels":[]}');
      final versions = FileVersions()..replaceCatalog({});
      expect(versions.mayHideUnread(firstContent), isFalse);
      await expectLater(
          versions.write(
              AssetServerClient(client: server.client), firstContent, bytes),
          throwsA(isA<AssetServerException>()));
      expect(versions.mayHideUnread(firstContent), isTrue);
    });
  });
}
