import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';

// In the mobile app a level with no questions shows "Soru bulunamadı." and
// can never be completed, so the next level, the next book and the book's
// reward never unlock. A book with no levels never counts as completed and
// blocks the books after it the same way. Both used to pass validation
// silently. They stay warnings: a freshly created level is empty until its
// questions are added, and an error would block saving the whole book.

BookModel _book(int id, int order) => BookModel(
      id: id,
      title: 'Kitap $id',
      description: 'd',
      assetImage: 'assets/images/book_$id.png',
      bookOrder: order,
      seriesId: 1,
      contentFile: 'book_$id.json',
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

List<ValidationIssue> _issues(Map<String, List<LevelModel>> files) =>
    ContentValidator().validateAll(ContentState(
      series: const [
        SeriesModel(
            id: 1, name: 'S', sortOrder: 1, isLocked: false, iconEmoji: 'A'),
      ],
      books: [_book(1, 1), _book(2, 2)],
      contentFiles: files,
      rewards: const [],
      hadiths: const [],
    ));

void main() {
  test('a level without questions is a warning that names the consequence',
      () {
    final issues = _issues({
      'book_1.json': [_level(1, 1, 1, 10), _level(2, 1, 2, 0)],
      'book_2.json': [_level(3, 2, 1, 10)],
    }).where((i) => i.jsonPath == r'$.levels[1].questions').toList();

    expect(issues, hasLength(1));
    expect(issues.single.severity, ValidationSeverity.warning);
    expect(issues.single.sourceFile, 'content/book_1.json');
    expect(issues.single.message, contains('can never be completed'));
  });

  test('a book without levels is a warning', () {
    final issues = _issues({
      'book_1.json': const [],
      'book_2.json': [_level(3, 2, 1, 10)],
    }).where((i) => i.message.contains('has no levels')).toList();

    expect(issues, hasLength(1));
    expect(issues.single.severity, ValidationSeverity.warning);
    expect(issues.single.sourceFile, 'content/book_1.json');
  });

  test('levels and books with content raise neither warning', () {
    final issues = _issues({
      'book_1.json': [_level(1, 1, 1, 10)],
      'book_2.json': [_level(3, 2, 1, 10)],
    }).where((i) =>
        i.message.contains('has no levels') ||
        i.message.contains('can never be completed'));

    expect(issues, isEmpty);
  });
}
