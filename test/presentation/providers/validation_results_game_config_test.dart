import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/game_config_models.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/reward_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/save_gating.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/validation_providers.dart';

// validationResultsProvider feeds the dashboard, the health score and
// per-file save gating. The lives rule (11.7) needs game_config.json, which
// lives in gameConfigProvider, not ContentState. An orphan content file
// (11.6) is a warning the admin tool cannot fix, so it must not block saving.

BookModel _book(int id) => BookModel(
  id: id,
  title: 'Kitap $id',
  description: 'd',
  assetImage: 'assets/images/book_$id.png',
  bookOrder: id,
  seriesId: 1,
  contentFile: 'book_$id.json',
);

RewardModel _reward(int bookId) => RewardModel(
  title: 'Odul $bookId',
  description: 'd',
  assetImage: 'assets/images/reward_$bookId.png',
  unlockBookId: bookId,
);

LevelModel _level(int id, int bookId, int order, int questionCount) =>
    LevelModel(
      id: id,
      bookId: bookId,
      categoryName: 'Cat',
      levelOrder: order,
      title: 'Level $id',
      unlockScore: 0,
      questions: [
        for (var i = 0; i < questionCount; i++)
          QuestionModel(
            id: id * 100 + i,
            questionText: 'Soru $id-$i',
            optionA: 'A',
            optionB: 'B',
            optionC: 'C',
            optionD: 'D',
            correctOption: 'A',
            explanation: 'e',
          ),
      ],
    );

ContentState _state(Map<String, List<LevelModel>> files) => ContentState(
  series: const [
    SeriesModel(
      id: 1,
      name: 'S',
      sortOrder: 1,
      isLocked: false,
      iconEmoji: 'A',
    ),
  ],
  books: [_book(1), _book(2)],
  contentFiles: files,
  rewards: [_reward(1), _reward(2)],
  hadiths: const [],
);

GameConfigState _config({required int lives}) => GameConfigState.defaults
    .copyWith(quiz: GameConfigState.defaults.quiz.copyWith(lives: lives));

ProviderContainer _container(ContentState state) {
  final container = ProviderContainer(
    overrides: [
      contentStateProvider.overrideWith((ref) => ContentNotifier(state)),
      // No asset server: the async missing-asset check contributes nothing.
      isServerConnectedProvider.overrideWithValue(false),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

List<ValidationIssue> _livesWarnings(ProviderContainer c) => c
    .read(validationResultsProvider)
    .where((i) => i.message.contains('lives'))
    .toList();

void main() {
  group('validationResultsProvider and game config lives', () {
    final files = {
      'book_1.json': [_level(1, 1, 1, 2)],
      'book_2.json': [_level(2, 2, 1, 5)],
    };

    test('surfaces the lives warning and follows game config edits', () {
      final container = _container(_state(files));
      final notifier = container.read(gameConfigProvider.notifier);

      notifier.importContent(_config(lives: 4));
      final warnings = _livesWarnings(container);
      expect(warnings, hasLength(1));
      expect(warnings.single.severity, ValidationSeverity.warning);
      expect(warnings.single.sourceFile, 'content/book_1.json');
      expect(
        container.read(validationWarningsProvider),
        contains(warnings.single),
      );
      final scoreWithWarning = container.read(healthScoreProvider);

      notifier.importContent(_config(lives: 2));
      expect(_livesWarnings(container), isEmpty);
      // One warning fewer is worth exactly 2 health points.
      expect(container.read(healthScoreProvider), scoreWithWarning + 2);
    });

    test('the lives warning does not block saving the content file', () {
      final container = _container(_state(files));
      container
          .read(gameConfigProvider.notifier)
          .importContent(_config(lives: 10));
      final issues = container.read(validationResultsProvider);

      expect(_livesWarnings(container), hasLength(2));
      expect(isSaveAllowedForFile('data/content/book_1.json', issues), isTrue);
      expect(isSaveAllowedForFile('data/content/book_2.json', issues), isTrue);
    });
  });

  test('a game config edit that keeps lives does not re-run the validator',
      () {
    final container = _container(_state({
      'book_1.json': [_level(1, 1, 1, 2)],
      'book_2.json': [_level(2, 2, 1, 5)],
    }));
    final notifier = container.read(gameConfigProvider.notifier);
    notifier.importContent(_config(lives: 4));
    final before = container.read(validationResultsProvider);

    notifier.importContent(
      _config(lives: 4).copyWith(comebackMinDays: 99),
    );

    expect(container.read(gameConfigProvider).comebackMinDays, 99);
    expect(identical(container.read(validationResultsProvider), before),
        isTrue,
        reason: 'only quiz.lives feeds the validator');
  });

  test('an orphan file claiming another book\'s levels blocks no save', () {
    final container = _container(
      _state({
        'book_1.json': [_level(1, 1, 1, 5)],
        'book_2.json': [_level(2, 2, 1, 5)],
        // Book 2 loads book_2.json, so these levels are never played.
        'book_4.json': [_level(3, 2, 1, 5)],
      }),
    );
    final issues = container.read(validationResultsProvider);

    final orphan =
        issues.where((i) => i.sourceFile == 'content/book_4.json').toList();
    expect(orphan, hasLength(1));
    expect(orphan.single.severity, ValidationSeverity.warning);
    expect(orphan.single.message, contains('players never see its only level'));
    for (final path in const [
      'data/content/book_4.json',
      'data/content/book_1.json',
      'data/content/book_2.json',
      'data/books.json',
      'data/series.json',
      'data/rewards.json',
    ]) {
      expect(isSaveAllowedForFile(path, issues), isTrue, reason: path);
    }
  });
}
