import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/id_counters.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/level_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/series_form.dart';

// A1: ids are permanent. A create form must never hand out an id at or below
// the issued counter, even when the counters rose after the form was opened
// (another form saved, the server counters were merged, undo of a delete...).

const _series = SeriesModel(
  id: 1,
  name: 'S1',
  sortOrder: 1,
  isLocked: false,
  iconEmoji: 'x',
);

const _book = BookModel(
  id: 1,
  title: 'B1',
  description: 'd',
  assetImage: 'assets/images/book_1/c.webp',
  bookOrder: 1,
  seriesId: 1,
  contentFile: 'book_1.json',
);

ContentState _base() => const ContentState(
      series: [_series],
      books: [_book],
      contentFiles: {'book_1.json': []},
      rewards: [],
      hadiths: [],
    );

void main() {
  group('notifier never issues an id at or below the counters', () {
    test('addSeries with a stale id below the series counter gets a fresh id',
        () {
      final n = ContentNotifier(_base());
      n.mergeIdCounters(const IdCounters(series: 5));
      n.addSeries(const SeriesModel(
        id: 2,
        name: 'New',
        sortOrder: 2,
        isLocked: false,
        iconEmoji: 'x',
      ));
      final added = n.state.series.where((s) => s.name == 'New').toList();
      expect(added, hasLength(1));
      expect(added.single.id, greaterThan(5));
    });

    test('addBook with a stale id below the book counter gets a fresh id', () {
      final n = ContentNotifier(_base());
      n.mergeIdCounters(const IdCounters(book: 7));
      n.addBook(const BookModel(
        id: 3,
        title: 'New',
        description: 'd',
        assetImage: 'assets/images/book_3/c.webp',
        bookOrder: 2,
        seriesId: 1,
        contentFile: 'book_3.json',
      ));
      final added = n.state.books.where((b) => b.title == 'New').toList();
      expect(added, hasLength(1));
      expect(added.single.id, greaterThan(7));
    });

    test('addLevel with a stale id below the level counter gets a fresh id',
        () {
      final n = ContentNotifier(_base());
      n.mergeIdCounters(const IdCounters(level: 9));
      n.addLevel(
        'book_1.json',
        const LevelModel(
          id: 4,
          bookId: 1,
          categoryName: 'c',
          levelOrder: 1,
          title: 'New',
          unlockScore: 0,
          questions: [],
        ),
      );
      final added = n.state.contentFiles['book_1.json']!
          .where((l) => l.title == 'New')
          .toList();
      expect(added, hasLength(1));
      expect(added.single.id, greaterThan(9));
    });
  });

  group('create forms assign the id on save', () {
    Future<ProviderContainer> pump(WidgetTester tester, Widget form) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          isServerConnectedProvider.overrideWithValue(false),
          contentStateProvider.overrideWith((ref) => ContentNotifier(_base())),
        ],
        child: MaterialApp(home: Scaffold(body: form)),
      ));
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    }

    testWidgets('series created after counters rose gets an id above them',
        (tester) async {
      final container = await pump(tester, const SeriesForm());
      container
          .read(contentStateProvider.notifier)
          .mergeIdCounters(const IdCounters(series: 6));

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), 'Fresh');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Icon Emoji *'), 'x');
      await tester.tap(find.widgetWithText(FilledButton, 'Create Series'));
      await tester.pumpAndSettle();

      final created = container
          .read(contentStateProvider)
          .series
          .where((s) => s.name == 'Fresh')
          .toList();
      expect(created, hasLength(1));
      expect(created.single.id, greaterThan(6));
    });

    testWidgets('level created after counters rose gets an id above them',
        (tester) async {
      final container = await pump(
        tester,
        const LevelForm(contentFile: 'book_1.json', bookId: 1),
      );
      container
          .read(contentStateProvider.notifier)
          .mergeIdCounters(const IdCounters(level: 8));

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Category Name *'), 'Cat');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Title *'), 'Fresh');
      await tester.tap(find.widgetWithText(FilledButton, 'Create Level'));
      await tester.pumpAndSettle();

      final created = container
          .read(contentStateProvider)
          .contentFiles['book_1.json']!
          .where((l) => l.title == 'Fresh')
          .toList();
      expect(created, hasLength(1));
      expect(created.single.id, greaterThan(8));
    });
  });
}
