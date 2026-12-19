import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';

// A12: the sorted list providers handed out a fresh list on every content
// change, so the whole content tree rebuilt on each keystroke-level edit.
// Edits that do not touch a list must not notify its listeners.

SeriesModel _series(int id) => SeriesModel(
      id: id,
      name: 'S$id',
      sortOrder: id,
      isLocked: false,
      iconEmoji: 'x',
    );

BookModel _book(int id, int seriesId) => BookModel(
      id: id,
      title: 'B$id',
      description: 'd',
      assetImage: 'assets/images/book_$id/c.webp',
      bookOrder: id,
      seriesId: seriesId,
      contentFile: 'book_$id.json',
    );

LevelModel _level(int id, int bookId) => LevelModel(
      id: id,
      bookId: bookId,
      categoryName: 'c',
      levelOrder: 1,
      title: 'L$id',
      unlockScore: 0,
      questions: const [],
    );

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(overrides: [
      contentStateProvider.overrideWith((ref) => ContentNotifier(ContentState(
            series: [_series(1), _series(2)],
            books: [_book(1, 1), _book(2, 2)],
            contentFiles: {
              'book_1.json': [_level(1, 1)],
              'book_2.json': [_level(2, 2)],
            },
            rewards: const [],
            hadiths: const [],
          ))),
    ]);
    addTearDown(container.dispose);
  });

  ContentNotifier notifier() => container.read(contentStateProvider.notifier);

  test('allSeriesProvider keeps its list when only a level changes', () async {
    var notifications = 0;
    container.listen(allSeriesProvider, (_, _) => notifications++);

    notifier().updateLevel('book_2.json', _level(2, 2).copyWith(title: 'new'));

    await container.pump();
    expect(notifications, 0);
  });

  test('booksForSeriesProvider keeps its list when another series changes',
      () async {
    var notifications = 0;
    container.listen(booksForSeriesProvider(1), (_, _) => notifications++);

    notifier().updateBook(_book(2, 2).copyWith(title: 'renamed'));

    await container.pump();
    expect(notifications, 0);
  });

  test('levelsForBookProvider keeps its list when another book changes', () async {
    var notifications = 0;
    container.listen(
        levelsForBookProvider('book_1.json'), (_, _) => notifications++);

    notifier().updateLevel('book_2.json', _level(2, 2).copyWith(title: 'new'));

    await container.pump();
    expect(notifications, 0);
  });

  test('a real change still reaches the listeners with the new order', () async {
    List<SeriesModel>? latest;
    container.listen(allSeriesProvider, (_, next) => latest = next);

    notifier().reorderSeries([2, 1]);

    await container.pump();
    expect(latest!.map((s) => s.id), [2, 1]);
  });
}
