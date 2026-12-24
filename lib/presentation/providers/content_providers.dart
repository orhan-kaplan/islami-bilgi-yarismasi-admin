import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/book_model.dart';
import '../../data/models/content_state.dart';
import '../../data/models/hadith_model.dart';
import '../../data/models/id_counters.dart';
import '../../data/models/level_model.dart';
import '../../data/models/question_model.dart';
import '../../data/models/reward_model.dart';
import '../../data/models/series_model.dart';

/// StateNotifier managing all content state with CRUD operations,
/// deletion guards, reordering, and auto-ID generation.
class ContentNotifier extends StateNotifier<ContentState> {
  ContentNotifier([ContentState? initialState])
      : super(initialState ?? ContentState.empty());

  /// Memoized maximum IDs from the constructor/imported baseline so we never
  /// mutate [initialState] in the constructor and never re-scan the full
  /// question tree on individual edits.
  IdCounters? _initialUsedIds;

  IdCounters get _floorIds => _initialUsedIds ??= super.state.usedIds;

  // ---------------------------------------------------------------------------
  // Import
  // ---------------------------------------------------------------------------

  /// Replaces the entire state with a new imported state.
  ///
  /// Questions without an id get one here (after the highest existing id).
  /// Callers keep the parsed state as the saved baseline, so the files whose
  /// questions were numbered show up as unsaved and auto-save writes the ids
  /// back to disk.
  ///
  /// [firstNewQuestionId] is the first of a range reserved on the server for
  /// those questions (see [missingQuestionIdCount]); numbering starts there
  /// unless the state's own counters are already higher.
  void importContent(ContentState newState, {int? firstNewQuestionId}) {
    final count = missingQuestionIdCount(newState);
    if (firstNewQuestionId != null) {
      // The reserved range is consumed by this numbering.
      _reserved[IdKind.question]!.removeAll(
          [for (var i = 0; i < count; i++) firstNewQuestionId + i]);
    }
    final numbered = _withQuestionIds(newState, firstNewQuestionId);
    final used = numbered.usedIds;
    if (firstNewQuestionId == null) {
      _localIds[IdKind.question]!
          .addAll([for (var i = 0; i < count; i++) used.question - i]);
    }
    _initialUsedIds = (_initialUsedIds ?? IdCounters.zero).atLeast(used);
    state = numbered.copyWith(
      idCounters: numbered.idCounters.atLeast(used),
    );
  }

  // ---------------------------------------------------------------------------
  // Series CRUD
  // ---------------------------------------------------------------------------

  /// Adds [series] and returns the id it was stored under.
  ///
  /// The series keeps its id only when that id is unused and either above
  /// the highest one ever issued or reserved through [acceptReservedIds].
  /// Any other id (in use, or at or below the counters because a create form
  /// opened before they rose, the server counters were merged, a second tab
  /// issued it) is replaced by [nextSeriesId]. Callers navigate to the
  /// returned id. An id is never handed out twice, not even one whose series
  /// was deleted.
  int addSeries(SeriesModel series) {
    final inUse = state.series.any((s) => s.id == series.id);
    final id = _keepOrNext(IdKind.series, series.id, inUse: inUse);
    final added = id == series.id ? series : series.copyWith(id: id);
    state = state.copyWith(
      series: [...state.series, added],
      idCounters: state.idCounters.atLeast(IdCounters(series: id)),
    );
    return id;
  }

  void updateSeries(SeriesModel updated) {
    state = state.copyWith(
      series: state.series.map((s) => s.id == updated.id ? updated : s).toList(),
    );
  }

  /// Deletes a series by ID. Returns false if the series has books (blocked).
  ///
  /// Remaining series are renumbered 1..N: a gap in sort_order is an
  /// error-level validation issue, which would block auto-save for
  /// series.json and keep the deletion from ever reaching disk.
  bool deleteSeries(int seriesId) {
    final hasBooks = state.books.any((b) => b.seriesId == seriesId);
    if (hasBooks) return false;
    final remaining = state.series.where((s) => s.id != seriesId).toList();
    state = state.copyWith(series: _compactSeriesSortOrder(remaining));
    return true;
  }

  /// Reorders series by assigning sequential sort_order values (1, 2, 3, ...)
  /// based on the provided list of IDs in the new order.
  ///
  /// IDs missing from [newOrder] are kept and appended after the listed ones,
  /// in their current sort_order. Dropping them would delete series through a
  /// path that bypasses the [deleteSeries] guard.
  void reorderSeries(List<int> newOrder) {
    final seriesMap = {for (final s in state.series) s.id: s};
    final placed = <int>{};
    final reordered = <SeriesModel>[];
    for (final id in newOrder) {
      final series = seriesMap[id];
      if (series != null && placed.add(id)) {
        reordered.add(series);
      }
    }
    final remaining = state.series.where((s) => !placed.contains(s.id)).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    reordered.addAll(remaining);

    state = state.copyWith(
      series: [
        for (var i = 0; i < reordered.length; i++)
          reordered[i].copyWith(sortOrder: i + 1),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Book CRUD
  // ---------------------------------------------------------------------------

  /// Adds [book] and returns the id it was stored under (same id rule as
  /// [addSeries]).
  ///
  /// When the id is replaced and the content file still follows the
  /// `book_<id>.json` default, or another book already uses it, the file
  /// becomes `book_<new id>.json` so the new book never shares a file with
  /// an existing (or deleted) book.
  int addBook(BookModel book) {
    final inUse = state.books.any((b) => b.id == book.id);
    final id = _keepOrNext(IdKind.book, book.id, inUse: inUse);
    var added = book;
    if (id != book.id) {
      final fileTaken =
          state.books.any((b) => b.contentFile == book.contentFile);
      added = book.copyWith(
        id: id,
        contentFile: fileTaken || book.contentFile == 'book_${book.id}.json'
            ? 'book_$id.json'
            : book.contentFile,
      );
    }
    final updatedMap = Map<String, List<LevelModel>>.from(state.contentFiles);
    updatedMap.putIfAbsent(added.contentFile, () => const []);
    state = state.copyWith(
      books: [...state.books, added],
      contentFiles: updatedMap,
      idCounters: state.idCounters.atLeast(IdCounters(book: id)),
    );
    return id;
  }

  void updateBook(BookModel updated) {
    final existing =
        state.books.where((b) => b.id == updated.id).firstOrNull;
    var next = updated;
    if (existing != null && existing.seriesId != updated.seriesId) {
      final destCount = state.books
          .where((b) => b.id != updated.id && b.seriesId == updated.seriesId)
          .length;
      next = updated.copyWith(bookOrder: destCount + 1);
    }
    var books = [
      for (final b in state.books) b.id == updated.id ? next : b,
    ];
    if (existing != null && existing.seriesId != updated.seriesId) {
      books = _compactBookOrder(books, existing.seriesId);
      books = _compactBookOrder(books, next.seriesId);
    }
    state = state.copyWith(books: books);
  }

  /// Deletes a book by ID. Returns false when the book still has levels in
  /// the contentFiles map, or when a reward still unlocks it (blocked).
  bool deleteBook(int bookId) {
    final book = state.books.firstWhere(
      (b) => b.id == bookId,
      orElse: () => throw StateError('Book not found: $bookId'),
    );
    final levels = state.contentFiles[book.contentFile];
    if (levels != null && levels.isNotEmpty) return false;
    // A reward's unlock_book_id error is reported against rewards.json, but
    // deleting a book only makes books.json dirty — per-file save gating would
    // never see the dangling reference and would write the deletion to disk.
    if (state.rewards.any((r) => r.unlockBookId == bookId)) return false;
    final updatedMap = Map<String, List<LevelModel>>.from(state.contentFiles);
    if (levels != null && levels.isEmpty) {
      updatedMap.remove(book.contentFile);
    }
    // Remaining books in this series are renumbered 1..N: a gap in
    // book_order is an error-level validation issue, which would block
    // auto-save for books.json and keep the deletion from ever reaching disk.
    final remaining = state.books.where((b) => b.id != bookId).toList();
    state = state.copyWith(
      books: _compactBookOrder(remaining, book.seriesId),
      contentFiles: updatedMap,
    );
    return true;
  }

  /// Reorders books within a series by assigning sequential book_order values
  /// (1, 2, 3, ...) based on the provided list of IDs in the new order.
  ///
  /// Books of the series missing from [newOrder] are kept and appended after
  /// the listed ones. Leaving their old book_order untouched made it collide
  /// with a freshly assigned one and broke the sequential rule.
  void reorderBooks(int seriesId, List<int> newOrder) {
    final seriesBooks = state.books.where((b) => b.seriesId == seriesId).toList()
      ..sort((a, b) => a.bookOrder.compareTo(b.bookOrder));
    final booksById = {for (final b in seriesBooks) b.id: b};
    final placed = <int>{};
    final ordered = <BookModel>[];
    for (final id in newOrder) {
      final book = booksById[id];
      if (book != null && placed.add(id)) {
        ordered.add(book);
      }
    }
    ordered.addAll(seriesBooks.where((b) => !placed.contains(b.id)));

    final orderById = {
      for (var i = 0; i < ordered.length; i++) ordered[i].id: i + 1,
    };
    state = state.copyWith(
      books: state.books.map((b) {
        final order = orderById[b.id];
        return order == null ? b : b.copyWith(bookOrder: order);
      }).toList(),
    );
  }

  // ---------------------------------------------------------------------------
  // Level CRUD
  // ---------------------------------------------------------------------------

  static int _maxQuestionIdIn(List<QuestionModel> questions) {
    var maxId = 0;
    for (final q in questions) {
      final id = q.id;
      if (id != null && id > maxId) maxId = id;
    }
    return maxId;
  }

  /// Adds a level to the specified content file's level list and returns the
  /// id it was stored under (same id rule as [addSeries]; level ids are unique
  /// across all books, so an id used in any file is replaced).
  int addLevel(String contentFile, LevelModel level) {
    final idTaken = state.contentFiles.values
        .expand((levels) => levels)
        .any((l) => l.id == level.id);
    final id = _keepOrNext(IdKind.level, level.id, inUse: idTaken);
    final added = id == level.id ? level : level.copyWith(id: id);
    final currentLevels = state.contentFiles[contentFile] ?? [];
    final updatedMap = Map<String, List<LevelModel>>.from(state.contentFiles);
    updatedMap[contentFile] = [...currentLevels, added];
    state = state.copyWith(
      contentFiles: updatedMap,
      idCounters: state.idCounters.atLeast(
        IdCounters(
          level: id,
          question: _maxQuestionIdIn(added.questions),
        ),
      ),
    );
    return id;
  }

  /// Updates a level by ID within the specified content file.
  void updateLevel(String contentFile, LevelModel updated) {
    final currentLevels = state.contentFiles[contentFile];
    if (currentLevels == null) return;
    final updatedMap = Map<String, List<LevelModel>>.from(state.contentFiles);
    updatedMap[contentFile] =
        currentLevels.map((l) => l.id == updated.id ? updated : l).toList();
    state = state.copyWith(
      contentFiles: updatedMap,
      idCounters: state.idCounters.atLeast(
        IdCounters(
          level: updated.id,
          question: _maxQuestionIdIn(updated.questions),
        ),
      ),
    );
  }

  /// Deletes a level and all its questions from the specified content file.
  /// Always succeeds.
  ///
  /// Remaining levels are renumbered 1..N: a gap in level_order is an
  /// error-level validation issue, which would block auto-save for the whole
  /// content file and keep the deletion from ever reaching disk.
  void deleteLevel(String contentFile, int levelId) {
    final currentLevels = state.contentFiles[contentFile];
    if (currentLevels == null) return;
    final remaining = currentLevels.where((l) => l.id != levelId).toList();
    final ranked = [...remaining]
      ..sort((a, b) => a.levelOrder.compareTo(b.levelOrder));
    final orderById = {
      for (var i = 0; i < ranked.length; i++) ranked[i].id: i + 1,
    };
    final updatedMap = Map<String, List<LevelModel>>.from(state.contentFiles);
    updatedMap[contentFile] = [
      for (final level in remaining)
        level.copyWith(levelOrder: orderById[level.id]),
    ];
    state = state.copyWith(contentFiles: updatedMap);
  }

  /// Reorders levels within a content file by assigning sequential level_order
  /// values (1, 2, 3, ...) based on the provided list of IDs in the new order.
  ///
  /// IDs missing from [newOrder] are kept and appended after the listed ones,
  /// in their current level_order — dropping them would delete levels (and
  /// their questions) without any confirmation.
  void reorderLevels(String contentFile, List<int> newOrder) {
    final currentLevels = state.contentFiles[contentFile];
    if (currentLevels == null) return;
    final levelMap = {for (final l in currentLevels) l.id: l};
    final placed = <int>{};
    final reordered = <LevelModel>[];
    for (final id in newOrder) {
      final level = levelMap[id];
      if (level != null && placed.add(id)) {
        reordered.add(level);
      }
    }
    final remaining =
        currentLevels.where((l) => !placed.contains(l.id)).toList()
          ..sort((a, b) => a.levelOrder.compareTo(b.levelOrder));
    reordered.addAll(remaining);

    final updatedMap = Map<String, List<LevelModel>>.from(state.contentFiles);
    updatedMap[contentFile] = [
      for (var i = 0; i < reordered.length; i++)
        reordered[i].copyWith(levelOrder: i + 1),
    ];
    state = state.copyWith(contentFiles: updatedMap);
  }

  // ---------------------------------------------------------------------------
  // Question CRUD
  // ---------------------------------------------------------------------------

  /// Adds a question to a level's question list within the specified content
  /// file and returns the id it was stored under.
  ///
  /// The question keeps its id only when that id was reserved through
  /// [acceptReservedIds] (and is not in use); otherwise it gets a fresh
  /// [nextQuestionId]: an id it carries (e.g. bulk JSON pasted from an older
  /// export) may belong to a deleted question whose user data the mobile app
  /// still holds.
  int? addQuestion(String contentFile, int levelId, QuestionModel question) =>
      addQuestions(contentFile, levelId, [question]).firstOrNull;

  /// Publish one change for the entire history entry. All consumers, including
  /// auto-save and recent edits, see the complete batch in insertion order.
  List<int> addQuestions(
    String contentFile,
    int levelId,
    List<QuestionModel> questions,
  ) {
    final currentLevels = state.contentFiles[contentFile];
    if (questions.isEmpty ||
        currentLevels == null ||
        !currentLevels.any((level) => level.id == levelId)) {
      return const [];
    }
    var next = nextQuestionId;
    final firstLocal = next;
    final assigned = <int>[];
    final additions = <QuestionModel>[];
    for (final question in questions) {
      final carried = question.id;
      // Reservations have already raised the counter past the whole range.
      final id = carried != null &&
              !_questionIdInUse(carried) &&
              _reserved[IdKind.question]!.remove(carried)
          ? carried
          : next++;
      assigned.add(id);
      additions.add(question.copyWith(id: id));
    }
    _localIds[IdKind.question]!
        .addAll([for (var id = firstLocal; id < next; id++) id]);
    final updatedMap = Map<String, List<LevelModel>>.from(state.contentFiles);
    updatedMap[contentFile] = [
      for (final level in currentLevels)
        if (level.id == levelId)
          level.copyWith(questions: [...level.questions, ...additions])
        else
          level,
    ];
    state = state.copyWith(
      contentFiles: updatedMap,
      idCounters: state.idCounters.atLeast(IdCounters(question: next - 1)),
    );
    return assigned;
  }

  bool _questionIdInUse(int id) => state.contentFiles.values
      .expand((levels) => levels)
      .expand((level) => level.questions)
      .any((q) => q.id == id);

  /// Updates a question at the specified index within a level.
  ///
  /// The slot keeps its existing id: forms build a fresh model without one,
  /// and a changed id would detach the question from everything the mobile
  /// app stored against it.
  void updateQuestion(
      String contentFile, int levelId, int questionIndex, QuestionModel updated) {
    final currentLevels = state.contentFiles[contentFile];
    if (currentLevels == null) return;
    var maxQId = 0;
    final updatedMap = Map<String, List<LevelModel>>.from(state.contentFiles);
    updatedMap[contentFile] = currentLevels.map((l) {
      if (l.id == levelId) {
        final newQuestions = List<QuestionModel>.from(l.questions);
        if (questionIndex >= 0 && questionIndex < newQuestions.length) {
          final existingId = newQuestions[questionIndex].id;
          final applied = existingId == null
              ? updated
              : updated.copyWith(id: existingId);
          newQuestions[questionIndex] = applied;
          if (applied.id != null && applied.id! > maxQId) {
            maxQId = applied.id!;
          }
        }
        return l.copyWith(questions: newQuestions);
      }
      return l;
    }).toList();
    state = state.copyWith(
      contentFiles: updatedMap,
      idCounters: maxQId > 0
          ? state.idCounters.atLeast(IdCounters(question: maxQId))
          : state.idCounters,
    );
  }

  /// Removes a question at the specified index within a level.
  void deleteQuestion(String contentFile, int levelId, int questionIndex) {
    final currentLevels = state.contentFiles[contentFile];
    if (currentLevels == null) return;
    final updatedMap = Map<String, List<LevelModel>>.from(state.contentFiles);
    updatedMap[contentFile] = currentLevels.map((l) {
      if (l.id == levelId) {
        final newQuestions = List<QuestionModel>.from(l.questions);
        if (questionIndex >= 0 && questionIndex < newQuestions.length) {
          newQuestions.removeAt(questionIndex);
        }
        return l.copyWith(questions: newQuestions);
      }
      return l;
    }).toList();
    state = state.copyWith(contentFiles: updatedMap);
  }

  // ---------------------------------------------------------------------------
  // Reward CRUD
  // ---------------------------------------------------------------------------

  void addReward(RewardModel reward) {
    state = state.copyWith(rewards: [...state.rewards, reward]);
  }

  void updateReward(int index, RewardModel updated) {
    final newRewards = List<RewardModel>.from(state.rewards);
    if (index >= 0 && index < newRewards.length) {
      newRewards[index] = updated;
    }
    state = state.copyWith(rewards: newRewards);
  }

  void deleteReward(int index) {
    final newRewards = List<RewardModel>.from(state.rewards);
    if (index >= 0 && index < newRewards.length) {
      newRewards.removeAt(index);
    }
    state = state.copyWith(rewards: newRewards);
  }

  // ---------------------------------------------------------------------------
  // Hadith CRUD
  // ---------------------------------------------------------------------------

  void addHadith(HadithModel hadith) {
    state = state.copyWith(hadiths: [...state.hadiths, hadith]);
  }

  void updateHadith(int index, HadithModel updated) {
    final newHadiths = List<HadithModel>.from(state.hadiths);
    if (index >= 0 && index < newHadiths.length) {
      newHadiths[index] = updated;
    }
    state = state.copyWith(hadiths: newHadiths);
  }

  void deleteHadith(int index) {
    final newHadiths = List<HadithModel>.from(state.hadiths);
    if (index >= 0 && index < newHadiths.length) {
      newHadiths.removeAt(index);
    }
    state = state.copyWith(hadiths: newHadiths);
  }

  // ---------------------------------------------------------------------------
  // Order compaction
  // ---------------------------------------------------------------------------

  List<SeriesModel> _compactSeriesSortOrder(List<SeriesModel> series) {
    final ranked = [...series]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final orderById = {
      for (var i = 0; i < ranked.length; i++) ranked[i].id: i + 1,
    };
    return [
      for (final s in series) s.copyWith(sortOrder: orderById[s.id]),
    ];
  }

  List<BookModel> _compactBookOrder(List<BookModel> books, int seriesId) {
    final seriesBooks = books.where((b) => b.seriesId == seriesId).toList()
      ..sort((a, b) => a.bookOrder.compareTo(b.bookOrder));
    final orderById = {
      for (var i = 0; i < seriesBooks.length; i++) seriesBooks[i].id: i + 1,
    };
    return [
      for (final b in books)
        orderById.containsKey(b.id) ? b.copyWith(bookOrder: orderById[b.id]) : b,
    ];
  }

  // ---------------------------------------------------------------------------
  // Auto-ID Generation
  // ---------------------------------------------------------------------------

  /// Every state change keeps [ContentState.idCounters] monotonically at or
  /// above the previous counters and initial floor without scanning the full
  /// question tree on unrelated mutations.
  @override
  set state(ContentState value) {
    final floor = _floorIds;
    super.state = value.copyWith(
      idCounters: value.idCounters.atLeast(super.state.idCounters).atLeast(floor),
    );
  }

  /// Raises [ContentState.idCounters] to at least [floor], field by field.
  ///
  /// Used to fold in the counters recorded on the server, so a session that
  /// was not loaded from it never issues (or writes back) a lower counter.
  /// Local values above [floor] are kept; content is otherwise untouched.
  void mergeIdCounters(IdCounters floor) {
    final merged = state.idCounters.atLeast(floor);
    if (merged == state.idCounters) return;
    state = state.copyWith(idCounters: merged);
  }

  /// Ids reserved on the server for this session and not committed yet (see
  /// [acceptReservedIds]).
  final Map<IdKind, Set<int>> _reserved = {
    for (final kind in IdKind.values) kind: <int>{},
  };

  /// Records ids [first]..[first]+[count]-1 of [kind] as reserved for this
  /// session and raises the counters to the last of them.
  ///
  /// The server-side reservation (a conditional write of the raised counters)
  /// is done by `ServerIdCountersSync`; this makes the add* methods accept
  /// the reserved ids although they sit at or below the counters.
  void acceptReservedIds(IdKind kind, int first, [int count = 1]) {
    if (count < 1) return;
    _reserved[kind]!.addAll([for (var i = 0; i < count; i++) first + i]);
    mergeIdCounters(IdCounters.only(kind, first + count - 1));
  }

  /// How many questions in [s] have no id yet ([importContent] numbers them).
  static int missingQuestionIdCount(ContentState s) => s.contentFiles.values
      .expand((levels) => levels)
      .expand((level) => level.questions)
      .where((q) => q.id == null)
      .length;

  /// Whether an entity of [kind] with [id] exists in the state.
  bool isIdInUse(IdKind kind, int id) => switch (kind) {
        IdKind.series => state.series.any((s) => s.id == id),
        IdKind.book => state.books.any((b) => b.id == id),
        IdKind.level => state.contentFiles.values
            .expand((levels) => levels)
            .any((l) => l.id == id),
        IdKind.question => _questionIdInUse(id),
      };

  /// Whether [id] is reserved for this session and not committed yet.
  bool holdsReservation(IdKind kind, int id) => _reserved[kind]!.contains(id);

  /// The next id for [kind]: one above the highest ever issued.
  int nextIdFor(IdKind kind) => _issued.of(kind) + 1;

  /// [requested] when it is unused and either above the issued counter or
  /// reserved for this session (the reservation is consumed); otherwise the
  /// next fresh id.
  int _keepOrNext(IdKind kind, int requested, {required bool inUse}) {
    if (!inUse && _reserved[kind]!.remove(requested)) return requested;
    final id =
        !inUse && requested > _issued.of(kind) ? requested : nextIdFor(kind);
    _localIds[kind]!.add(id);
    return id;
  }

  // ---------------------------------------------------------------------------
  // Ids issued without the server
  // ---------------------------------------------------------------------------

  /// Ids issued from the local counters alone, so the server may have given
  /// them to something else. `ServerIdCountersSync.settleLocalIds` replaces
  /// those before the work is saved.
  final Map<IdKind, Set<int>> _localIds = {
    for (final kind in IdKind.values) kind: <int>{},
  };

  bool get hasLocalIds => _localIds.values.any((ids) => ids.isNotEmpty);

  /// Treats the local ids as settled; with [imported], only the ones that
  /// came with those files.
  void forgetLocalIds([ContentState? imported]) {
    if (imported == null) {
      for (final ids in _localIds.values) {
        ids.clear();
      }
      return;
    }
    final levels = imported.contentFiles.values.expand((l) => l);
    _localIds[IdKind.series]!.removeAll(imported.series.map((s) => s.id));
    _localIds[IdKind.book]!.removeAll(imported.books.map((b) => b.id));
    _localIds[IdKind.level]!.removeAll(levels.map((l) => l.id));
    _localIds[IdKind.question]!
        .removeAll(levels.expand((l) => l.questions).map((q) => q.id));
  }

  /// Picks an unused id for every local id at or below [taken], and raises
  /// the counters over them so nothing else gets one meanwhile.
  Map<IdKind, Map<int, int>> planLocalIds(IdCounters taken) {
    mergeIdCounters(taken);
    return {
      for (final kind in IdKind.values)
        kind: () {
          var next = nextIdFor(kind);
          final moves = {
            for (final id in _localIds[kind]!.toList()..sort())
              if (id <= taken.of(kind)) id: next++,
          };
          mergeIdCounters(IdCounters.only(kind, next - 1));
          return moves;
        }(),
    };
  }

  /// Renumbers by the [moves] of [planLocalIds], references and
  /// `book_<id>.json` names included. Returns how many items got a new id.
  int settleLocalIds(Map<IdKind, Map<int, int>> moves) {
    forgetLocalIds();
    var moved = 0;
    int own(IdKind kind, int id) {
      final to = moves[kind]![id];
      if (to != null) moved++;
      return to ?? id;
    }

    int ref(IdKind kind, int id) => moves[kind]![id] ?? id;

    // Auto-save compares slices by identity: a rebuilt but equal list would
    // queue its file.
    List<T> slice<T>(List<T> items, T Function(T) renumber) {
      final next = [for (final item in items) renumber(item)];
      return listEquals(next, items) ? items : next;
    }

    final renamed = <String, String>{};
    final books = slice(state.books, (b) {
      final id = own(IdKind.book, b.id);
      final file = 'book_$id.json';
      if (id != b.id &&
          b.contentFile == 'book_${b.id}.json' &&
          !state.contentFiles.containsKey(file)) {
        renamed[b.contentFile] = file;
      }
      return b.copyWith(
        id: id,
        seriesId: ref(IdKind.series, b.seriesId),
        contentFile: renamed[b.contentFile],
      );
    });
    final next = state.copyWith(
      series: slice(
          state.series, (s) => s.copyWith(id: own(IdKind.series, s.id))),
      books: books,
      contentFiles: {
        for (final MapEntry(:key, :value) in state.contentFiles.entries)
          renamed[key] ?? key: slice(
            value,
            (l) => l.copyWith(
              id: own(IdKind.level, l.id),
              bookId: ref(IdKind.book, l.bookId),
              questions: slice(
                l.questions,
                (q) => q.id == null
                    ? q
                    : q.copyWith(id: own(IdKind.question, q.id!)),
              ),
            ),
          ),
      },
      rewards: slice(
          state.rewards,
          (r) =>
              r.copyWith(unlockBookId: ref(IdKind.book, r.unlockBookId))),
    );
    if (moved > 0) state = next;
    return moved;
  }

  /// Highest issued ids, including any present in an unmutated constructor state.
  IdCounters get _issued => state.idCounters.atLeast(_floorIds);

  /// Returns the next series ID: one above the highest ever issued.
  int get nextSeriesId => _issued.series + 1;

  /// Returns the next book ID: one above the highest ever issued.
  int get nextBookId => _issued.book + 1;

  /// Returns the next question ID: one above the highest ever issued across
  /// all content files.
  int get nextQuestionId => _issued.question + 1;

  /// Gives every question that has no id the next free one, walking files in
  /// key order so the numbering is deterministic.
  static ContentState _withQuestionIds(ContentState s, [int? firstId]) {
    if (missingQuestionIdCount(s) == 0) return s;

    final floor = s.idCounters.atLeast(s.usedIds).question + 1;
    var next = firstId != null && firstId > floor ? firstId : floor;
    final numbered = <String, List<LevelModel>>{};
    for (final name in s.contentFiles.keys.toList()..sort()) {
      numbered[name] = [
        for (final level in s.contentFiles[name]!)
          level.copyWith(questions: [
            for (final q in level.questions)
              q.id != null ? q : q.copyWith(id: next++),
          ]),
      ];
    }
    // Keep the map's original key order.
    return s.copyWith(contentFiles: {
      for (final name in s.contentFiles.keys) name: numbered[name]!,
    });
  }

  /// Returns the next level ID: one above the highest ever issued across
  /// ALL content files.
  int get nextLevelId => _issued.level + 1;
}

// =============================================================================
// Providers
// =============================================================================

/// Core mutable state provider for all content.
final contentStateProvider =
    StateNotifierProvider<ContentNotifier, ContentState>(
  (ref) => ContentNotifier(),
);

/// A list compared element by element, so a `select` on it only fires when
/// the selected items really changed.
class _ItemsKey<T> {
  const _ItemsKey(this.items);
  final List<T> items;

  @override
  bool operator ==(Object other) =>
      other is _ItemsKey<T> && listEquals(other.items, items);

  @override
  int get hashCode => Object.hashAll(items);
}

// The sorted list providers below select only the slice they show. Watching
// the whole content state handed out a fresh list on every edit anywhere, and
// the content tree rebuilt completely on each one.

/// Derived provider returning all series sorted by sortOrder.
final allSeriesProvider = Provider<List<SeriesModel>>((ref) {
  final series = ref.watch(contentStateProvider.select((s) => s.series));
  return List<SeriesModel>.from(series)
    ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
});

/// Derived provider returning books for a specific series, sorted by bookOrder.
final booksForSeriesProvider =
    Provider.family<List<BookModel>, int>((ref, seriesId) {
  final books = ref.watch(contentStateProvider.select((s) => _ItemsKey([
        for (final b in s.books)
          if (b.seriesId == seriesId) b,
      ])));
  return List<BookModel>.from(books.items)
    ..sort((a, b) => a.bookOrder.compareTo(b.bookOrder));
});

/// Books a reward may unlock: those without a reward yet, plus
/// [editingBookId] (the book of the reward being edited).
///
/// The app supports one reward per book (see the validator's reward rule), so
/// the reward forms only offer these.
List<BookModel> booksAvailableForReward(
  ContentState state, {
  int? editingBookId,
}) {
  final rewarded = state.rewards.map((r) => r.unlockBookId).toSet();
  return [
    for (final b in state.books)
      if (b.id == editingBookId || !rewarded.contains(b.id)) b,
  ];
}

/// Derived provider returning levels for a content file, sorted by levelOrder.
final levelsForBookProvider =
    Provider.family<List<LevelModel>, String>((ref, contentFile) {
  final levels = ref.watch(contentStateProvider
      .select((s) => s.contentFiles[contentFile] ?? const <LevelModel>[]));
  return List<LevelModel>.from(levels)
    ..sort((a, b) => a.levelOrder.compareTo(b.levelOrder));
});
