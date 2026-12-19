import 'dart:math' as math;

/// The entities that carry a permanent id tracked by [IdCounters].
enum IdKind { series, book, level, question }

/// The highest id ever issued per entity, persisted in `data/id_counters.json`.
///
/// The mobile app keeps progress, statistics, learned items and favorites by
/// level/question id and syncs content into installed databases by id. An id
/// handed out a second time (after its item was deleted) would attach the old
/// item's user data to a new one, so new ids always go above these counters,
/// and the counters never go down — not on delete, not on undo.
///
/// The mobile app does not read this file; it exists for the admin tool.
class IdCounters {
  final int series;
  final int book;
  final int level;
  final int question;

  const IdCounters({
    this.series = 0,
    this.book = 0,
    this.level = 0,
    this.question = 0,
  });

  static const zero = IdCounters();

  factory IdCounters.fromJson(Map<String, dynamic> json) => IdCounters(
        series: json['last_series_id'] as int? ?? 0,
        book: json['last_book_id'] as int? ?? 0,
        level: json['last_level_id'] as int? ?? 0,
        question: json['last_question_id'] as int? ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'last_series_id': series,
        'last_book_id': book,
        'last_level_id': level,
        'last_question_id': question,
      };

  /// Field-wise maximum of this and [other].
  IdCounters atLeast(IdCounters other) => IdCounters(
        series: math.max(series, other.series),
        book: math.max(book, other.book),
        level: math.max(level, other.level),
        question: math.max(question, other.question),
      );

  /// Counters that are zero except [kind], which is [value].
  factory IdCounters.only(IdKind kind, int value) => switch (kind) {
        IdKind.series => IdCounters(series: value),
        IdKind.book => IdCounters(book: value),
        IdKind.level => IdCounters(level: value),
        IdKind.question => IdCounters(question: value),
      };

  /// The counter for [kind].
  int of(IdKind kind) => switch (kind) {
        IdKind.series => series,
        IdKind.book => book,
        IdKind.level => level,
        IdKind.question => question,
      };

  IdCounters copyWith({int? series, int? book, int? level, int? question}) =>
      IdCounters(
        series: series ?? this.series,
        book: book ?? this.book,
        level: level ?? this.level,
        question: question ?? this.question,
      );

  @override
  bool operator ==(Object other) =>
      other is IdCounters &&
      other.series == series &&
      other.book == book &&
      other.level == level &&
      other.question == question;

  @override
  int get hashCode => Object.hash(series, book, level, question);

  @override
  String toString() =>
      'IdCounters(series: $series, book: $book, level: $level, '
      'question: $question)';
}
