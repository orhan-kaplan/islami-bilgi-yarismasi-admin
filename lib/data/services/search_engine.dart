import '../models/book_model.dart';
import '../models/content_state.dart';

/// Result of a search/filter operation on the content tree.
///
/// Contains both the directly matching item IDs and the IDs of items
/// that should be visible (matching items + their ancestors).
class SearchResult {
  final Set<int> matchingSeriesIds;
  final Set<int> matchingBookIds;
  final Set<int> matchingLevelIds;
  /// Matching questions as `(levelId, questionIndex)`.
  final Set<(int, int)> matchingQuestionKeys;
  final Set<int> visibleSeriesIds;
  final Set<int> visibleBookIds;
  final Set<int> visibleLevelIds;

  const SearchResult({
    required this.matchingSeriesIds,
    required this.matchingBookIds,
    required this.matchingLevelIds,
    this.matchingQuestionKeys = const {},
    required this.visibleSeriesIds,
    required this.visibleBookIds,
    required this.visibleLevelIds,
  });

  /// Returns true if question [questionIndex] inside [levelId] matched the
  /// query.
  bool isQuestionMatch(int levelId, int questionIndex) =>
      matchingQuestionKeys.contains((levelId, questionIndex));
}

/// Pure-function service for Turkish-normalized text search across content.
class SearchEngine {
  /// Folds Turkish case and decomposed letters while keeping i and ı distinct.
  static String normalize(String input) {
    final cached = _normalized[input];
    if (cached != null) return cached;
    final result = _normalizeUncached(input);
    if (_normalized.length >= _normalizedCacheLimit) _normalized.clear();
    _normalized[input] = result;
    return result;
  }

  /// Normalized form per source string. Every search re-normalizes every
  /// series name, title and question text of the tree; those strings rarely
  /// change between keystrokes, so they are normalized once. Cleared when it
  /// grows past [_normalizedCacheLimit] so edited-away texts do not pile up.
  static final Map<String, String> _normalized = {};
  static const int _normalizedCacheLimit = 50000;

  static String _normalizeUncached(String input) {
    final buffer = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final char = input[i];
      // Compose before lowercasing so I + dot above stays dotted.
      if (i + 1 < input.length) {
        final composed = switch ((char, input[i + 1])) {
          ('I', '\u0307') => 'i',
          ('C' || 'c', '\u0327') => 'ç',
          ('S' || 's', '\u0327') => 'ş',
          ('G' || 'g', '\u0306') => 'ğ',
          ('O' || 'o', '\u0308') => 'ö',
          ('U' || 'u', '\u0308') => 'ü',
          _ => null,
        };
        if (composed != null) {
          buffer.write(composed);
          i++;
          continue;
        }
      }
      switch (char) {
        case 'İ':
          buffer.write('i');
        case 'I':
          buffer.write('ı');
        case 'Ö':
          buffer.write('ö');
        case 'Ü':
          buffer.write('ü');
        case 'Ş':
          buffer.write('ş');
        case 'Ç':
          buffer.write('ç');
        case 'Ğ':
          buffer.write('ğ');
        default:
          buffer.write(char.toLowerCase());
      }
    }
    return buffer.toString();
  }

  /// Returns IDs of matching items and their ancestors.
  ///
  /// Searches series names, book titles, level titles, and question text.
  /// When a child item matches, all its ancestors are included in the
  /// visible sets to maintain tree structure.
  ///
  /// The query is trimmed first: surrounding whitespace (a pasted title, a
  /// stray space) must not hide a match.
  static SearchResult filter(ContentState state, String query) {
    final normalizedQuery = normalize(query.trim());

    final matchingSeriesIds = <int>{};
    final matchingBookIds = <int>{};
    final matchingLevelIds = <int>{};
    final matchingQuestionKeys = <(int, int)>{};
    final visibleSeriesIds = <int>{};
    final visibleBookIds = <int>{};
    final visibleLevelIds = <int>{};

    // Check series names
    for (final series in state.series) {
      if (normalize(series.name).contains(normalizedQuery)) {
        matchingSeriesIds.add(series.id);
      }
    }

    // Check book titles
    for (final book in state.books) {
      if (normalize(book.title).contains(normalizedQuery)) {
        matchingBookIds.add(book.id);
        visibleSeriesIds.add(book.seriesId);
      }
    }

    // Check levels and questions
    for (final entry in state.contentFiles.entries) {
      final contentFile = entry.key;
      final levels = entry.value;

      // Find the book that owns this content file
      final parentBook = _findBookByContentFile(state, contentFile);

      for (final level in levels) {
        // Check level title
        if (normalize(level.title).contains(normalizedQuery)) {
          matchingLevelIds.add(level.id);
          if (parentBook != null) {
            visibleBookIds.add(parentBook.id);
            visibleSeriesIds.add(parentBook.seriesId);
          }
        }

        // Check question text
        for (int qi = 0; qi < level.questions.length; qi++) {
          final question = level.questions[qi];
          if (normalize(question.questionText).contains(normalizedQuery)) {
            matchingQuestionKeys.add((level.id, qi));
            visibleLevelIds.add(level.id);
            if (parentBook != null) {
              visibleBookIds.add(parentBook.id);
              visibleSeriesIds.add(parentBook.seriesId);
            }
          }
        }
      }
    }

    // All matching items are also visible
    visibleSeriesIds.addAll(matchingSeriesIds);
    visibleBookIds.addAll(matchingBookIds);
    visibleLevelIds.addAll(matchingLevelIds);

    return SearchResult(
      matchingSeriesIds: matchingSeriesIds,
      matchingBookIds: matchingBookIds,
      matchingLevelIds: matchingLevelIds,
      matchingQuestionKeys: matchingQuestionKeys,
      visibleSeriesIds: visibleSeriesIds,
      visibleBookIds: visibleBookIds,
      visibleLevelIds: visibleLevelIds,
    );
  }

  /// Finds the book whose contentFile matches the given filename.
  static BookModel? _findBookByContentFile(
    ContentState state,
    String contentFile,
  ) {
    for (final book in state.books) {
      if (book.contentFile == contentFile) {
        return book;
      }
    }
    return null;
  }
}
