import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/id_counters.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_file_mapping.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/zip_exporter.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/zip_importer.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';

import '../../helpers/question_ids.dart';

// The mobile app keeps a player's progress, statistics and learned items by
// level/question id, and syncs content into installed databases by id. An id
// handed out again after a delete (next = max + 1) attached the old item's
// data to the new one. The highest id ever issued is now persisted in
// data/id_counters.json and new ids always go above it.

QuestionModel _q(String text, {int? id}) => QuestionModel(
      id: id,
      questionText: text,
      optionA: 'A',
      optionB: 'B',
      optionC: 'C',
      optionD: 'D',
      correctOption: 'A',
      explanation: 'why',
    );

LevelModel _level(int id, int order, List<QuestionModel> questions) =>
    LevelModel(
      id: id,
      bookId: 1,
      categoryName: 'Cat',
      levelOrder: order,
      title: 'Level $id',
      unlockScore: 0,
      assetImage: 'assets/images/book_1/level.webp',
      questions: questions,
    );

ContentState _state({IdCounters idCounters = IdCounters.zero}) => ContentState(
      series: const [
        SeriesModel(
          id: 1,
          name: 'Series',
          sortOrder: 1,
          isLocked: false,
          iconEmoji: 'A',
        ),
      ],
      books: const [
        BookModel(
          id: 1,
          title: 'Book',
          description: 'Desc',
          assetImage: 'assets/images/book.png',
          bookOrder: 1,
          seriesId: 1,
          contentFile: 'book_1.json',
        ),
      ],
      contentFiles: {
        'book_1.json': [
          _level(1, 1, [_q('a', id: 1), _q('b', id: 2)]),
          _level(2, 2, [_q('c', id: 3)]),
        ],
      },
      rewards: const [],
      hadiths: const [],
      idCounters: idCounters,
    );

void main() {
  test('IdCounters round-trips through JSON', () {
    const counters =
        IdCounters(series: 4, book: 3, level: 20, question: 189);
    final json = counters.toJson();
    expect(json, {
      'last_series_id': 4,
      'last_book_id': 3,
      'last_level_id': 20,
      'last_question_id': 189,
    });
    expect(IdCounters.fromJson(json), counters);
  });

  group('ContentNotifier never hands out an id twice', () {
    test('a deleted top level id is not given to the next level', () {
      final notifier = ContentNotifier()..importContent(_state());
      expect(notifier.nextLevelId, 3);

      notifier.deleteLevel('book_1.json', 2);
      expect(notifier.nextLevelId, 3,
          reason: 'level 2 was issued; max+1 would hand it out again');
    });

    test('a deleted top question id is not given to the next question', () {
      final notifier = ContentNotifier()..importContent(_state());
      notifier.deleteQuestion('book_1.json', 2, 0); // question 3

      notifier.addQuestion('book_1.json', 1, _q('new'));

      final ids = [
        for (final l in notifier.state.contentFiles['book_1.json']!)
          for (final q in l.questions) q.id,
      ];
      expect(ids, [1, 2, 4]);
    });

    test('a pasted question keeps no stale id of its own', () {
      final notifier = ContentNotifier()..importContent(_state());
      notifier.deleteQuestion('book_1.json', 2, 0); // frees id 3 in content

      // Bulk JSON pasted from an older export still carries id 3.
      notifier.addQuestion('book_1.json', 1, _q('pasted', id: 3));

      final added = notifier.state.contentFiles['book_1.json']!.first
          .questions.last;
      expect(added.id, 4);
    });

    test('undo does not roll the counters back', () {
      final notifier = ContentNotifier()..importContent(_state());
      final before = notifier.state;
      notifier.addQuestion('book_1.json', 1, _q('new')); // id 4

      // Undo restores the earlier state through importContent.
      notifier.importContent(before);
      expect(notifier.state.idCounters.question, 4);
      expect(notifier.nextQuestionId, 5);
    });

    test('counters loaded from disk win over the ids still in content', () {
      final notifier = ContentNotifier()
        ..importContent(_state(
          idCounters:
              const IdCounters(series: 9, book: 9, level: 50, question: 500),
        ));
      expect(notifier.nextSeriesId, 10);
      expect(notifier.nextBookId, 10);
      expect(notifier.nextLevelId, 51);
      expect(notifier.nextQuestionId, 501);
    });

    test('importContent raises counters to the ids actually in content', () {
      final notifier = ContentNotifier()..importContent(_state());
      expect(notifier.state.idCounters,
          const IdCounters(series: 1, book: 1, level: 2, question: 3));
    });
  });

  test('a counter change is saved to data/id_counters.json', () {
    final before = withQuestionIds(_state());
    final after = before.copyWith(
      idCounters: before.idCounters.copyWith(question: 99),
    );
    expect(getChangedFiles(before, after), ['data/id_counters.json']);

    final merged = mergeSavedFileIntoBaseline(
        before, after, 'data/id_counters.json');
    expect(merged.idCounters.question, 99);
  });

  group('auto-load', () {
    Future<ContentState> load({String? countersJson}) async {
      final content = json.encode({
        'levels': [
          _level(1, 1, [_q('a', id: 1)]).toJson(),
        ],
      });
      final files = <String, String>{
        '/api/health':
            '{"status": "ok", "assetsRoot": "/tmp", "readWrite": true}',
        '/api/files/data/series.json': json.encode(
            _state().series.map((s) => s.toJson()).toList()),
        '/api/files/data/books.json':
            json.encode(_state().books.map((b) => b.toJson()).toList()),
        '/api/files/data/rewards.json': '[]',
        '/api/files/data/hadiths.json': '[]',
        '/api/list/data/content':
            '[{"name": "book_1.json", "path": "data/content/book_1.json", '
                '"size": 1, "type": "file"}]',
        '/api/files/data/content/book_1.json': content,
        '/api/files/data/id_counters.json': ?countersJson,
      };
      final container = ProviderContainer(
        overrides: [
          assetServerClientProvider.overrideWithValue(
            AssetServerClient(
              baseUrl: 'http://localhost:8080',
              client: MockClient((request) async {
                final body = files[request.url.path];
                return body == null
                    ? http.Response('{"error": "not found"}', 404)
                    : http.Response(body, 200);
              }),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(autoLoadProvider.notifier)
          .performAutoLoad(force: true);
      expect(container.read(autoLoadProvider), AutoLoadStatus.loaded);
      return container.read(contentStateProvider);
    }

    test('reads the persisted counters', () async {
      final state = await load(
        countersJson: '{"last_series_id": 1, "last_book_id": 1, '
            '"last_level_id": 7, "last_question_id": 42}',
      );
      expect(state.idCounters.level, 7);
      expect(state.idCounters.question, 42);
    });

    test('a missing counters file falls back to the ids in content', () async {
      final state = await load();
      expect(state.idCounters,
          const IdCounters(series: 1, book: 1, level: 1, question: 1));
    });
  });

  test('ZIP export carries the counters and import reads them back', () {
    final state = ContentNotifier()
      ..importContent(_state(
        idCounters:
            const IdCounters(series: 1, book: 1, level: 30, question: 300),
      ));

    final zip = ZipExporter().exportZip(state.state);
    final names = ZipDecoder().decodeBytes(zip).files.map((f) => f.name);
    expect(names, contains('id_counters.json'));

    final (imported, _) = ZipImporter().importZip(zip);
    expect(imported.idCounters.question, 300);
    expect(imported.idCounters.level, 30);
  });
}
