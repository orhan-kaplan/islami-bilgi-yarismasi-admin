import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';

import '../../helpers/file_versions.dart';

// The mobile app keys learned items, favorites and backups by question id and
// syncs content updates into installed databases by it, so every question
// needs a stable, globally unique id that survives edits and reorders.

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

LevelModel _level(int id, int bookId, List<QuestionModel> questions) =>
    LevelModel(
      id: id,
      bookId: bookId,
      categoryName: 'Cat',
      levelOrder: 1,
      title: 'Level $id',
      unlockScore: 0,
      questions: questions,
    );

ContentState _state(Map<String, List<LevelModel>> files) => ContentState(
      series: const [
        SeriesModel(
          id: 1,
          name: 'Series',
          sortOrder: 1,
          isLocked: false,
          iconEmoji: 'A',
        ),
      ],
      books: [
        for (final entry in files.entries)
          BookModel(
            id: entry.value.first.bookId,
            title: 'Book',
            description: 'Desc',
            assetImage: 'assets/images/book.png',
            bookOrder: entry.value.first.bookId,
            seriesId: 1,
            contentFile: entry.key,
          ),
      ],
      contentFiles: files,
      rewards: const [],
      hadiths: const [],
    );

List<int?> _ids(ContentState state, String file) => [
      for (final level in state.contentFiles[file]!)
        for (final q in level.questions) q.id,
    ];

class _Connected extends StateNotifier<ServerConnectivity>
    implements ServerConnectivityNotifier {
  _Connected() : super(ServerConnectivity.connected);
}

class _AlreadyLoadedAutoLoad extends StateNotifier<AutoLoadStatus>
    implements AutoLoadNotifier {
  _AlreadyLoadedAutoLoad() : super(AutoLoadStatus.loaded);

  @override
  bool get hasLoadedOnce => true;

  @override
  bool get loadedFromServer => true;

  @override
  Future<void> performAutoLoad({bool force = false}) async {}

  @override
  void markSessionLoaded() {}

  @override
  void markSyncedToServer() {}
}

void main() {
  group('QuestionModel id', () {
    test('round-trips through JSON', () {
      final json = _q('Soru', id: 42).toJson();
      expect(json['id'], 42);
      expect(QuestionModel.fromJson(json).id, 42);
    });

    test('takes part in equality', () {
      expect(_q('Soru', id: 1), isNot(_q('Soru', id: 2)));
    });
  });

  group('ContentNotifier question ids', () {
    test('importContent fills missing ids after the highest existing one', () {
      final notifier = ContentNotifier();
      notifier.importContent(_state({
        'book_1.json': [
          _level(1, 1, [_q('a', id: 7), _q('b')]),
        ],
        'book_2.json': [
          _level(2, 2, [_q('c'), _q('d', id: 3)]),
        ],
      }));

      expect(_ids(notifier.state, 'book_1.json'), [7, 8]);
      expect(_ids(notifier.state, 'book_2.json'), [9, 3]);
    });

    test('addQuestion assigns the next id across all files', () {
      final notifier = ContentNotifier(_state({
        'book_1.json': [
          _level(1, 1, [_q('a', id: 4)]),
        ],
        'book_2.json': [
          _level(2, 2, [_q('b', id: 10)]),
        ],
      }));

      notifier.addQuestion('book_1.json', 1, _q('new'));

      expect(_ids(notifier.state, 'book_1.json'), [4, 11]);
    });

    test('updateQuestion keeps the edited question\'s id', () {
      final notifier = ContentNotifier(_state({
        'book_1.json': [
          _level(1, 1, [_q('a', id: 4), _q('b', id: 5)]),
        ],
      }));

      // Forms build a fresh QuestionModel without an id.
      notifier.updateQuestion('book_1.json', 1, 1, _q('b edited'));

      final level = notifier.state.contentFiles['book_1.json']!.single;
      expect(level.questions[1].questionText, 'b edited');
      expect(level.questions[1].id, 5);
    });
  });

  group('ContentValidator question ids', () {
    List<ValidationIssue> idErrors(ContentState state) => ContentValidator()
        .validateAll(state)
        .where((i) =>
            i.severity == ValidationSeverity.error &&
            i.jsonPath.endsWith('.id') &&
            i.jsonPath.contains('questions'))
        .toList();

    test('a missing id is an error', () {
      final issues = idErrors(_state({
        'book_1.json': [
          _level(1, 1, [_q('a')]),
        ],
      }));
      expect(issues.single.jsonPath, r'$.levels[0].questions[0].id');
    });

    test('a non-positive id is an error', () {
      final issues = idErrors(_state({
        'book_1.json': [
          _level(1, 1, [_q('a', id: 0)]),
        ],
      }));
      expect(issues, hasLength(1));
    });

    test('an id shared across files blocks both files', () {
      final issues = idErrors(_state({
        'book_1.json': [
          _level(1, 1, [_q('a', id: 5)]),
        ],
        'book_2.json': [
          _level(2, 2, [_q('b', id: 5)]),
        ],
      }));
      expect(
        issues.map((i) => i.sourceFile).toSet(),
        {'content/book_1.json', 'content/book_2.json'},
      );
    });
  });

  test('ids filled in on load are written back to the server', () async {
    final puts = <http.Request>[];
    final container = ProviderContainer(
      overrides: [
        replaceableFiles,
        assetServerClientProvider.overrideWithValue(
          AssetServerClient(
            baseUrl: 'http://localhost:8080',
            client: MockClient((request) async {
              if (request.method == 'PUT') puts.add(request);
              // No id_counters.json on the server yet: the counters write
              // reads it first, and a 200 with an empty body is malformed.
              if (request.method == 'GET') {
                return http.Response('{"error":"Not found"}', 404);
              }
              return http.Response('', 200);
            }),
          ),
        ),
        serverConnectivityProvider.overrideWith((ref) => _Connected()),
        autoLoadProvider.overrideWith((ref) => _AlreadyLoadedAutoLoad()),
      ],
    );
    addTearDown(container.dispose);

    // What auto-load does: the parsed files become the saved baseline, the
    // notifier holds them with ids filled in.
    final loaded = _state({
      'book_1.json': [
        _level(1, 1, [_q('a'), _q('b')]),
      ],
    });
    container.read(contentStateProvider.notifier).importContent(loaded);
    container.read(savedBaselineProvider.notifier).state = loaded;

    expect(container.read(isDirtyProvider), isTrue,
        reason: 'disk still lacks the ids');

    container.read(autoSaveControllerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 2500));

    final bookPuts =
        puts.where((r) => r.url.path.endsWith('data/content/book_1.json'));
    expect(bookPuts, isNotEmpty);
    final written = json.decode(bookPuts.last.body) as Map<String, dynamic>;
    final questions = (written['levels'] as List).single['questions'] as List;
    expect(questions.map((q) => (q as Map)['id']), [1, 2]);
    expect(container.read(isDirtyProvider), isFalse);
  });
}
