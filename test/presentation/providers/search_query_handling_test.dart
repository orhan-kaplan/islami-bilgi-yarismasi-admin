import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/search_engine.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/search_providers.dart';

// A13: the query is trimmed and the (expensive) tree filter is debounced
// instead of running on every keystroke.

const _state = ContentState(
  series: [
    SeriesModel(
      id: 1,
      name: 'Siyer',
      sortOrder: 1,
      isLocked: false,
      iconEmoji: 'x',
    ),
  ],
  books: [
    BookModel(
      id: 1,
      title: 'Mekke Dönemi',
      description: 'd',
      assetImage: 'assets/images/book_1/c.webp',
      bookOrder: 1,
      seriesId: 1,
      contentFile: 'book_1.json',
    ),
  ],
  contentFiles: {'book_1.json': []},
  rewards: [],
  hadiths: [],
);

void main() {
  test('Turkish Unicode pairs match in both query and book title', () {
    const composed = 'İslam Çç Şş Ğğ Öö Üü';
    const decomposed = 'I\u0307slam C\u0327c\u0327 S\u0327s\u0327 '
        'G\u0306g\u0306 O\u0308o\u0308 U\u0308u\u0308';
    final state = _state.copyWith(
      books: [
        _state.books.single.copyWith(title: composed),
        _state.books.single.copyWith(
          id: 2,
          title: decomposed,
          contentFile: 'book_2.json',
        ),
      ],
      contentFiles: {..._state.contentFiles, 'book_2.json': []},
    );

    for (final query in [composed, decomposed, 'islam çç şş ğğ öö üü']) {
      final result = SearchEngine.filter(state, '  $query  ');
      expect(result.matchingBookIds, {1, 2});
      expect(result.visibleSeriesIds, {1});
    }
    expect(SearchEngine.filter(state, 'Islam').matchingBookIds, isEmpty);
  });

  test('preserves unrelated combining marks and dotless I', () {
    expect(
      SearchEngine.normalize('Iıİi I\u0307 i\u0307 A\u0308 C\u0301 S\u0327\u0301'),
      'ııii i i\u0307 a\u0308 c\u0301 ş\u0301',
    );
  });

  group('SearchEngine.filter trims the query', () {
    test('surrounding whitespace does not hide a matching book', () {
      final trimmed = SearchEngine.filter(_state, 'Mekke');
      final padded = SearchEngine.filter(_state, '  Mekke ');

      expect(trimmed.matchingBookIds, {1});
      expect(padded.matchingBookIds, trimmed.matchingBookIds);
      expect(padded.visibleSeriesIds, trimmed.visibleSeriesIds);
    });
  });

  group('searchResultProvider debounce', () {
    ProviderContainer makeContainer() {
      final c = ProviderContainer(overrides: [
        contentStateProvider.overrideWith((ref) => ContentNotifier(_state)),
      ]);
      return c;
    }

    testWidgets('rapid typing yields one filtered result after the pause',
        (tester) async {
      final container = makeContainer();
      final seen = <SearchResult?>[];
      container.listen(searchResultProvider, (_, next) => seen.add(next));

      final query = container.read(searchQueryProvider.notifier);
      query.state = 'M';
      await tester.pump(const Duration(milliseconds: 20));
      query.state = 'Me';
      await tester.pump(const Duration(milliseconds: 20));
      query.state = 'Mekke';
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump();

      expect(seen, isEmpty,
          reason: 'no filter result may be produced while the user is typing');

      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(seen, hasLength(1));
      expect(seen.single!.matchingBookIds, {1});
      container.dispose();
      await tester.pump();
    });

    testWidgets('a whitespace-padded query filters like the trimmed one',
        (tester) async {
      final container = makeContainer();
      container.listen(searchResultProvider, (_, _) {});
      container.read(searchQueryProvider.notifier).state = '  Mekke ';
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(container.read(searchResultProvider)!.matchingBookIds, {1});
      container.dispose();
      await tester.pump();
    });
  });
}
