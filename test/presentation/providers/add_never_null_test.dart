import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';

// Review nit 5d: add* must not refuse (return null) when the id is in use:
// callers navigate to the returned id, which would open the existing entity.
// An in-use id is replaced by a fresh one instead.

void main() {
  const existingSeries = SeriesModel(
    id: 1,
    name: 'Existing',
    sortOrder: 1,
    isLocked: false,
    iconEmoji: 'x',
  );
  const existingBook = BookModel(
    id: 1,
    title: 'Existing',
    description: 'd',
    assetImage: 'assets/images/book_1/c.webp',
    bookOrder: 1,
    seriesId: 1,
    contentFile: 'book_1.json',
  );
  const existingLevel = LevelModel(
    id: 1,
    bookId: 1,
    categoryName: 'c',
    levelOrder: 1,
    title: 'Existing',
    unlockScore: 0,
    questions: [],
  );

  ContentNotifier notifier() => ContentNotifier(const ContentState(
        series: [existingSeries],
        books: [existingBook],
        contentFiles: {
          'book_1.json': [existingLevel],
        },
        rewards: [],
        hadiths: [],
      ));

  test('addSeries with an in-use id stores a new series under a fresh id', () {
    final n = notifier();
    final id = n.addSeries(existingSeries.copyWith(name: 'New'));

    expect(id, isNotNull);
    expect(id, isNot(1));
    expect(n.state.series.map((s) => s.id).toSet(), hasLength(2));
    expect(n.state.series.singleWhere((s) => s.id == 1).name, 'Existing');
    expect(n.state.series.singleWhere((s) => s.name == 'New').id, id);
  });

  test('addBook with an in-use id stores a new book under a fresh id', () {
    final n = notifier();
    final id = n.addBook(existingBook.copyWith(title: 'New'));

    expect(id, isNotNull);
    expect(id, isNot(1));
    expect(n.state.books.map((b) => b.id).toSet(), hasLength(2));
    expect(n.state.books.singleWhere((b) => b.id == 1).title, 'Existing');
    final added = n.state.books.singleWhere((b) => b.title == 'New');
    expect(added.id, id);
    expect(added.contentFile, isNot('book_1.json'),
        reason: 'the new book must not share the existing book\'s file');
  });

  test('addLevel with an in-use id stores a new level under a fresh id', () {
    final n = notifier();
    final id = n.addLevel('book_1.json', existingLevel.copyWith(title: 'New'));

    expect(id, isNotNull);
    expect(id, isNot(1));
    final levels = n.state.contentFiles['book_1.json']!;
    expect(levels.map((l) => l.id).toSet(), hasLength(2));
    expect(levels.singleWhere((l) => l.id == 1).title, 'Existing');
    expect(levels.singleWhere((l) => l.title == 'New').id, id);
  });
}
