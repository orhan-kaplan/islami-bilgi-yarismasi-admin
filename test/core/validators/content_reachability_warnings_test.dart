import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/reward_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/save_gating.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/zip_exporter.dart';

// Content the mobile app never shows or can never finish:
// - a content file no book names is never loaded (DatabaseSeeder only reads
//   files a book names), so its questions never reach players (11.6). The
//   admin tool cannot fix that, so it is one warning per file that must not
//   block saving or export, and it stays silent where 10.2, 10.13 or the
//   content_file multi-reference error already report the root cause;
// - a book without a reward ends without a badge (11.8).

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
  group('orphan content file', () {
    List<ValidationIssue> issuesFor(String sourceFile, ContentState state) =>
        ContentValidator()
            .validateAll(state)
            .where((i) => i.sourceFile == sourceFile)
            .toList();

    test('one warning per file whose levels belong to a book loading '
        'another file', () {
      final issues = issuesFor(
        'content/book_4.json',
        _state(
          files: {
            'book_1.json': [_level(1, 1, 1, 5)],
            'book_2.json': [_level(2, 2, 1, 5)],
            // Book 2 loads book_2.json, so these levels are never played.
            'book_4.json': [
              _level(3, 2, 1, 5),
              _level(4, 2, 2, 5),
              _level(5, 2, 3, 5),
            ],
          },
        ),
      );

      expect(issues, hasLength(1));
      final issue = issues.single;
      expect(issue.severity, ValidationSeverity.warning);
      expect(issue.jsonPath, r'$');
      expect(
        issue.message,
        'Content file "book_4.json" is named by no book, so the app never '
        'loads it and players never see its 3 levels. Its levels belong to '
        'book "Kitap 2" (ID 2), which loads "book_2.json". Fix it on disk: '
        "delete or rename the file, or set a book's content_file to "
        '"book_4.json" in books.json',
      );
    });

    test('an orphan file without levels is worded without a level count', () {
      final issues = issuesFor(
        'content/book_4.json',
        _state(
          files: {
            'book_1.json': [_level(1, 1, 1, 5)],
            'book_2.json': [_level(2, 2, 1, 5)],
            'book_4.json': [],
          },
        ),
      );

      expect(issues, hasLength(1));
      expect(issues.single.severity, ValidationSeverity.warning);
      expect(
        issues.single.message,
        'Content file "book_4.json" has no levels and is named by no book, '
        'so the app never loads it. Fix it on disk: delete or rename the '
        "file, or set a book's content_file to \"book_4.json\" in books.json",
      );
    });

    test('files that every book names raise no orphan issue', () {
      final issues = ContentValidator().validateAll(
        _state(
          files: {
            'book_1.json': [_level(1, 1, 1, 5)],
            'book_2.json': [_level(2, 2, 1, 5)],
          },
        ),
      );

      expect(issues.where((i) => i.message.contains('named by no book')),
          isEmpty);
    });

    for (final (misnamed, levels) in [
      ('Book_1.json', [_level(1, 1, 1, 5)]),
      ('content/book_1.json', [_level(1, 1, 1, 5)]),
      // Without levels only the file name can link it to the book.
      ('Book_1.json', <LevelModel>[]),
    ]) {
      test('a book naming missing "$misnamed" while book_1.json (with '
          '${levels.length} level(s)) exists: only 10.13 fires', () {
        final books = [_book(1), _book(2)];
        books[0] = books[0].copyWith(contentFile: misnamed);
        final issues = ContentValidator().validateAll(
          _state(
            books: books,
            files: {
              'book_1.json': levels,
              'book_2.json': [_level(2, 2, 1, 5)],
            },
          ),
        );

        expect(issues.where((i) => i.sourceFile == 'content/book_1.json'),
            isEmpty);
        expect(
          issues.where(
            (i) =>
                i.sourceFile == 'books.json' &&
                i.jsonPath == r'$[0].content_file' &&
                i.message == 'No content file found for "$misnamed"',
          ),
          hasLength(1),
        );
      });
    }

    test('an orphan file whose levels name no book: only 10.2 fires', () {
      final issues = issuesFor(
        'content/book_4.json',
        _state(
          files: {
            'book_1.json': [_level(1, 1, 1, 5)],
            'book_2.json': [_level(2, 2, 1, 5)],
            'book_4.json': [_level(3, 4, 1, 5), _level(4, 4, 2, 5)],
          },
        ),
      );

      expect(issues, hasLength(2));
      for (final (i, issue) in issues.indexed) {
        expect(issue.severity, ValidationSeverity.error);
        expect(issue.jsonPath, '\$.levels[$i].book_id');
        expect(issue.message, contains('non-existent book ID: 4'));
      }
    });

    test('two books sharing a file: the orphan left over is reported only by '
        'the multi-reference error', () {
      final books = [_book(1), _book(2)];
      // Book 2 should load book_2.json but names book 1's file.
      books[1] = books[1].copyWith(contentFile: 'book_1.json');
      final issues = ContentValidator().validateAll(
        _state(
          books: books,
          files: {
            'book_1.json': [_level(1, 1, 1, 5)],
            'book_2.json': [_level(2, 2, 1, 5)],
          },
        ),
      );

      expect(issues.where((i) => i.sourceFile == 'content/book_2.json'),
          isEmpty);
      expect(
        issues
            .where((i) => i.message.contains('is referenced by multiple books'))
            .map((i) => i.jsonPath),
        [r'$[0].content_file', r'$[1].content_file'],
      );
    });

    test('an orphan file blocks neither its auto-save nor ZIP export', () {
      final state = _state(
        files: {
          'book_1.json': [_level(1, 1, 1, 5)],
          'book_2.json': [_level(2, 2, 1, 5)],
          'book_4.json': [_level(3, 2, 1, 5)],
          'book_5.json': [],
        },
      );
      final issues = ContentValidator().validateAll(state);

      expect(
        issues.where((i) => i.message.contains('named by no book')),
        hasLength(2),
      );
      expect(
        isSaveAllowedForFile('data/content/book_4.json', issues),
        isTrue,
      );
      expect(
        isSaveAllowedForFile('data/content/book_5.json', issues),
        isTrue,
      );
      expect(() => ZipExporter().exportZip(state), returnsNormally);
    });
  });

  group('book without a reward', () {
    test('warns for a book that no reward unlocks', () {
      final issues = ContentValidator()
          .validateAll(
            _state(
              files: {
                'book_1.json': [_level(1, 1, 1, 5)],
                'book_2.json': [_level(2, 2, 1, 5)],
              },
              rewards: [_reward(1, 1)],
            ),
          )
          .where((i) => i.message.contains('no reward'))
          .toList();

      expect(issues, hasLength(1));
      expect(issues.single.severity, ValidationSeverity.warning);
      expect(issues.single.message, contains('Kitap 2'));
    });

    test('books that all have a reward raise no such warning', () {
      final issues = ContentValidator().validateAll(
        _state(
          files: {
            'book_1.json': [_level(1, 1, 1, 5)],
            'book_2.json': [_level(2, 2, 1, 5)],
          },
        ),
      );

      expect(issues.where((i) => i.message.contains('no reward')), isEmpty);
    });
  });
}
