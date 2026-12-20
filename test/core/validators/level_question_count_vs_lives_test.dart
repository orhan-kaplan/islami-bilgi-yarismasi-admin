import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/reward_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';

// A level with fewer questions than lives cannot be failed: stars come only
// from the lives left at the end (11.7, warning).
//
// game_config.json is not part of ContentState, so the validator receives
// the lives count as an optional named argument, `validateAll(state,
// lives: ...)`. Without it the rule does not run.

BookModel _book(int id) => BookModel(
  id: id,
  title: 'Kitap $id',
  description: 'd',
  assetImage: 'assets/images/book_$id.png',
  bookOrder: id,
  seriesId: 1,
  contentFile: 'book_$id.json',
);

RewardModel _reward(int id, int bookId) => RewardModel(
  title: 'Odul $id',
  description: 'd',
  assetImage: 'assets/images/reward_$id.png',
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

ContentState _state({
  List<BookModel>? books,
  required Map<String, List<LevelModel>> files,
  List<RewardModel>? rewards,
}) => ContentState(
  series: const [
    SeriesModel(
      id: 1,
      name: 'S',
      sortOrder: 1,
      isLocked: false,
      iconEmoji: 'A',
    ),
  ],
  books: books ?? [_book(1), _book(2)],
  contentFiles: files,
  rewards: rewards ?? [_reward(1, 1), _reward(2, 2)],
  hadiths: const [],
);

void main() {
  group('level with fewer questions than lives', () {
    final files = {
      'book_1.json': [_level(1, 1, 1, 2), _level(2, 1, 2, 3)],
      'book_2.json': [_level(3, 2, 1, 5)],
    };

    test('question count warnings distinguish empty and short levels', () {
      final validator = ContentValidator();
      final settings = [null, for (var lives = 1; lives <= 16; lives++) lives];
      for (var count = 0; count <= 15; count++) {
        final state = _state(
          books: [_book(1)],
          rewards: [_reward(1, 1)],
          files: {
            'book_1.json': [_level(1, 1, 1, count)],
          },
        );
        for (final lives in settings) {
          final issues = validator
              .validateAll(state, lives: lives)
              .where(
                (i) =>
                    i.sourceFile == 'content/book_1.json' &&
                    i.jsonPath == r'$.levels[0].questions',
              );
          final reason = 'questions=$count, lives=$lives';
          if (count > 0 && (lives == null || count >= lives)) {
            expect(issues, isEmpty, reason: reason);
            continue;
          }
          expect(issues, hasLength(1), reason: reason);
          expect(
            issues.single.severity,
            ValidationSeverity.warning,
            reason: reason,
          );
          expect(
            issues.single.message,
            contains(count == 0 ? 'no questions' : 'have $lives lives'),
            reason: reason,
          );
        }
      }
    });

    test('warns for a level with fewer questions than lives', () {
      final issues = ContentValidator()
          .validateAll(_state(files: files), lives: 3)
          .where((i) => i.message.contains('lives'))
          .toList();

      expect(issues, hasLength(1));
      expect(issues.single.severity, ValidationSeverity.warning);
      expect(issues.single.sourceFile, 'content/book_1.json');
      expect(issues.single.jsonPath, r'$.levels[0].questions');
    });

    test('a level with exactly as many questions as lives is fine', () {
      final issues = ContentValidator()
          .validateAll(_state(files: files), lives: 2)
          .where((i) => i.message.contains('lives'));

      expect(issues, isEmpty);
    });

    test('a level without questions gets only the empty-level warning', () {
      final issues = ContentValidator()
          .validateAll(
            _state(
              files: {
                'book_1.json': [_level(1, 1, 1, 0)],
                'book_2.json': [_level(3, 2, 1, 5)],
              },
            ),
            lives: 3,
          )
          .where(
            (i) =>
                i.jsonPath == r'$.levels[0].questions' &&
                i.sourceFile == 'content/book_1.json',
          )
          .toList();

      expect(issues, hasLength(1));
      expect(issues.single.message, contains('no questions'));
    });

    test('without a game config the rule does not run', () {
      final issues = ContentValidator()
          .validateAll(_state(files: files))
          .where((i) => i.message.contains('lives'));

      expect(issues, isEmpty);
    });
  });
}
