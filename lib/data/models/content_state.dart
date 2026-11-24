import 'package:flutter/foundation.dart';

import 'book_model.dart';
import 'hadith_model.dart';
import 'id_counters.dart';
import 'level_model.dart';
import 'reward_model.dart';
import 'series_model.dart';

/// Immutable aggregate state holding all content in memory.
///
/// This is the single source of truth for the admin tool. Content enters
/// via ZIP import and is exported back as a ZIP archive.
class ContentState {
  final List<SeriesModel> series;
  final List<BookModel> books;
  final Map<String, List<LevelModel>> contentFiles;
  final List<RewardModel> rewards;
  final List<HadithModel> hadiths;

  /// Highest ids ever issued (`data/id_counters.json`); see [IdCounters].
  final IdCounters idCounters;

  const ContentState({
    required this.series,
    required this.books,
    required this.contentFiles,
    required this.rewards,
    required this.hadiths,
    this.idCounters = IdCounters.zero,
  });

  /// Highest ids actually present in this state's content.
  IdCounters get usedIds {
    int maxOf(Iterable<int> ids) => ids.fold(0, (m, id) => id > m ? id : m);
    final levels = contentFiles.values.expand((l) => l);
    return IdCounters(
      series: maxOf(series.map((s) => s.id)),
      book: maxOf(books.map((b) => b.id)),
      level: maxOf(levels.map((l) => l.id)),
      question: maxOf(levels
          .expand((l) => l.questions)
          .map((q) => q.id)
          .whereType<int>()),
    );
  }

  /// Creates an empty state with no content loaded.
  factory ContentState.empty() {
    return const ContentState(
      series: [],
      books: [],
      contentFiles: {},
      rewards: [],
      hadiths: [],
    );
  }

  /// Whether any quiz-content slice has been populated.
  ///
  /// Used to decide whether a first auto-load would clobber ZIP / in-memory
  /// work. Counts hadiths and rewards too — a hadiths-only import is still
  /// local content.
  bool get hasAnyContent =>
      series.isNotEmpty ||
      books.isNotEmpty ||
      contentFiles.isNotEmpty ||
      rewards.isNotEmpty ||
      hadiths.isNotEmpty;

  ContentState copyWith({
    List<SeriesModel>? series,
    List<BookModel>? books,
    Map<String, List<LevelModel>>? contentFiles,
    List<RewardModel>? rewards,
    List<HadithModel>? hadiths,
    IdCounters? idCounters,
  }) {
    return ContentState(
      series: series ?? this.series,
      books: books ?? this.books,
      contentFiles: contentFiles ?? this.contentFiles,
      rewards: rewards ?? this.rewards,
      hadiths: hadiths ?? this.hadiths,
      idCounters: idCounters ?? this.idCounters,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ContentState &&
        listEquals(other.series, series) &&
        listEquals(other.books, books) &&
        mapEquals(other.contentFiles, contentFiles) &&
        listEquals(other.rewards, rewards) &&
        listEquals(other.hadiths, hadiths) &&
        other.idCounters == idCounters;
  }

  @override
  int get hashCode {
    return Object.hash(
      Object.hashAll(series),
      Object.hashAll(books),
      // MapEntry `==`/`hashCode` override etmez ve `entries` her çağrıda yeni
      // nesne üretir; doğrudan hash'lemek aynı instance için bile farklı sonuç
      // veriyordu. Anahtar/değer çiftlerini sırasız birleştirmek hem kararlı
      // hem de `==` içindeki `mapEquals` ile tutarlı.
      Object.hashAllUnordered([
        for (final entry in contentFiles.entries)
          Object.hash(entry.key, entry.value),
      ]),
      Object.hashAll(rewards),
      Object.hashAll(hadiths),
      idCounters,
    );
  }

  @override
  String toString() {
    return 'ContentState(series: ${series.length}, books: ${books.length}, '
        'contentFiles: ${contentFiles.length}, rewards: ${rewards.length}, '
        'hadiths: ${hadiths.length})';
  }
}
