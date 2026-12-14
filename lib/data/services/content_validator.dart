import '../../core/constants/validation_rules.dart';
import '../../core/utils/text_comparison.dart';
import '../models/book_model.dart';
import '../models/content_state.dart';
import '../models/question_model.dart';

/// Severity of a validation issue.
enum ValidationSeverity { error, warning }

/// A single validation issue found by [ContentValidator].
class ValidationIssue {
  final ValidationSeverity severity;

  /// The relevant JSON file, e.g. `"series.json"`, `"content/book_1.json"`.
  final String sourceFile;

  /// A JSON-path style locator, e.g. `"$.levels[0].questions[2].correct_option"`.
  final String jsonPath;

  /// Human-readable description of the problem.
  final String message;

  const ValidationIssue({
    required this.severity,
    required this.sourceFile,
    required this.jsonPath,
    required this.message,
  });

  @override
  String toString() =>
      'ValidationIssue(${severity.name}, $sourceFile, $jsonPath, $message)';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ValidationIssue &&
        other.severity == severity &&
        other.sourceFile == sourceFile &&
        other.jsonPath == jsonPath &&
        other.message == message;
  }

  @override
  int get hashCode => Object.hash(severity, sourceFile, jsonPath, message);
}

/// Pure-function validator that checks a [ContentState] against all
/// structural and semantic rules.
///
/// Given the same [ContentState], [validateAll] always returns the same
/// list of issues.
/// One broken rule of a single question: the JSON field it concerns
/// (e.g. `option_c`) and a readable message.
class QuestionRuleViolation {
  final String field;
  final String message;

  const QuestionRuleViolation(this.field, this.message);
}

class ContentValidator {
  /// Runs **all** error-level and warning-level checks and returns every issue found.
  ///
  /// [lives] (`quiz.lives` from `game_config.json`) is not part of
  /// [ContentState] — the game config has its own state and validator — so
  /// the rule that depends on it (11.7) only runs when it is given.
  List<ValidationIssue> validateAll(
    ContentState state, {
    int? lives,
  }) {
    final issues = <ValidationIssue>[];

    // Error-level checks
    _validateSeriesIds(state, issues);
    _validateBookIds(state, issues);
    _validateLevelIds(state, issues);
    _validateQuestionIds(state, issues);
    _validateBookSeriesFK(state, issues);
    _validateLevelBookFK(state, issues);
    _validateRewardBookFK(state, issues);
    _validateContentFileBookIdConsistency(state, issues);
    _validateSeriesSortOrder(state, issues);
    _validateBookOrder(state, issues);
    _validateLevelOrder(state, issues);
    _validateQuestions(state, issues);
    _validateContentFileExistence(state, issues);
    _validateAssetImages(state, issues);
    _validateRequiredFields(state, issues);

    // Warning-level checks
    _validateEmptyExplanation(state, issues);
    _validateDuplicateQuestionText(state, issues);
    _validateEmptyLevelsAndBooks(state, issues);
    _validateOrphanContentFiles(state, issues);
    if (lives != null) {
      _validateLevelsShorterThanLives(state, lives, issues);
    }
    _validateBooksWithoutReward(state, issues);

    return issues;
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.5  Series IDs — unique positive integers
  // ──────────────────────────────────────────────────────────────────
  void _validateSeriesIds(ContentState state, List<ValidationIssue> issues) {
    final seen = <int>{};
    for (var i = 0; i < state.series.length; i++) {
      final s = state.series[i];
      if (s.id <= 0) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'series.json',
          jsonPath: '\$[$i].id',
          message: 'Series ID must be a positive integer, got ${s.id}',
        ));
      }
      if (!seen.add(s.id)) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'series.json',
          jsonPath: '\$[$i].id',
          message: 'Duplicate series ID: ${s.id}',
        ));
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.4  Book IDs — unique positive integers
  // ──────────────────────────────────────────────────────────────────
  void _validateBookIds(ContentState state, List<ValidationIssue> issues) {
    final seen = <int>{};
    for (var i = 0; i < state.books.length; i++) {
      final b = state.books[i];
      if (b.id <= 0) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$i].id',
          message: 'Book ID must be a positive integer, got ${b.id}',
        ));
      }
      if (!seen.add(b.id)) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$i].id',
          message: 'Duplicate book ID: ${b.id}',
        ));
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.1  Level IDs — unique positive integers across ALL books
  // ──────────────────────────────────────────────────────────────────
  void _validateLevelIds(ContentState state, List<ValidationIssue> issues) {
    // Remember where each ID was first seen. Save gating only blocks the file
    // an issue names, so reporting a collision against the file that happens
    // to be iterated second would let the other one be written to disk.
    final firstSeen = <int, (String sourceFile, int index)>{};
    final reportedFirst = <int>{};

    ValidationIssue duplicate(String sourceFile, int index, int id) =>
        ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: sourceFile,
          jsonPath: '\$.levels[$index].id',
          message: 'Duplicate level ID across all books: $id',
        );

    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var i = 0; i < levels.length; i++) {
        final level = levels[i];
        if (level.id <= 0) {
          issues.add(ValidationIssue(
            severity: ValidationSeverity.error,
            sourceFile: fileName,
            jsonPath: '\$.levels[$i].id',
            message: 'Level ID must be a positive integer, got ${level.id}',
          ));
        }
        final first = firstSeen[level.id];
        if (first == null) {
          firstSeen[level.id] = (fileName, i);
          continue;
        }
        if (reportedFirst.add(level.id)) {
          issues.add(duplicate(first.$1, first.$2, level.id));
        }
        issues.add(duplicate(fileName, i, level.id));
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.1b Question IDs — required, unique positive integers across ALL books
  // ──────────────────────────────────────────────────────────────────
  /// The mobile app keys learned items, favorites and backups by question id
  /// and updates installed databases in place by it, so a missing or shared
  /// id would attach a user's data to the wrong question.
  void _validateQuestionIds(ContentState state, List<ValidationIssue> issues) {
    // Same first-seen bookkeeping as level ids: both colliding files must be
    // blocked, not just the one iterated second.
    final firstSeen = <int, (String sourceFile, String jsonPath)>{};
    final reportedFirst = <int>{};

    ValidationIssue issue(String sourceFile, String jsonPath, String message) =>
        ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: sourceFile,
          jsonPath: jsonPath,
          message: message,
        );

    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var li = 0; li < levels.length; li++) {
        final questions = levels[li].questions;
        for (var qi = 0; qi < questions.length; qi++) {
          final path = '\$.levels[$li].questions[$qi].id';
          final id = questions[qi].id;
          if (id == null) {
            issues.add(issue(fileName, path, 'Question ID is required'));
            continue;
          }
          if (id <= 0) {
            issues.add(issue(fileName, path,
                'Question ID must be a positive integer, got $id'));
          }
          final first = firstSeen[id];
          if (first == null) {
            firstSeen[id] = (fileName, path);
            continue;
          }
          final message = 'Duplicate question ID across all books: $id';
          if (reportedFirst.add(id)) {
            issues.add(issue(first.$1, first.$2, message));
          }
          issues.add(issue(fileName, path, message));
        }
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.3  Book → Series FK
  // ──────────────────────────────────────────────────────────────────
  void _validateBookSeriesFK(
      ContentState state, List<ValidationIssue> issues) {
    final seriesIds = state.series.map((s) => s.id).toSet();
    for (var i = 0; i < state.books.length; i++) {
      final b = state.books[i];
      if (!seriesIds.contains(b.seriesId)) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$i].series_id',
          message:
              'Book "${b.title}" references non-existent series ID: ${b.seriesId}',
        ));
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.2  Level → Book FK
  // ──────────────────────────────────────────────────────────────────
  void _validateLevelBookFK(
      ContentState state, List<ValidationIssue> issues) {
    final bookIds = state.books.map((b) => b.id).toSet();
    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var i = 0; i < levels.length; i++) {
        final level = levels[i];
        if (!bookIds.contains(level.bookId)) {
          issues.add(ValidationIssue(
            severity: ValidationSeverity.error,
            sourceFile: fileName,
            jsonPath: '\$.levels[$i].book_id',
            message:
                'Level "${level.title}" references non-existent book ID: ${level.bookId}',
          ));
        }
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.15  Reward → Book FK
  // ──────────────────────────────────────────────────────────────────
  void _validateRewardBookFK(
      ContentState state, List<ValidationIssue> issues) {
    final bookIds = state.books.map((b) => b.id).toSet();
    for (var i = 0; i < state.rewards.length; i++) {
      final r = state.rewards[i];
      if (!bookIds.contains(r.unlockBookId)) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'rewards.json',
          jsonPath: '\$[$i].unlock_book_id',
          message:
              'Reward "${r.title}" references non-existent book ID: ${r.unlockBookId}',
        ));
      }
    }

    // 10.27  One reward per book: the mobile app fetches a book's reward with
    // getSingleOrNull, which throws on a second row and leaves the player
    // stuck on the quiz screen after finishing the book.
    final indexesByBook = <int, List<int>>{};
    for (var i = 0; i < state.rewards.length; i++) {
      indexesByBook.putIfAbsent(state.rewards[i].unlockBookId, () => []).add(i);
    }
    for (final entry in indexesByBook.entries) {
      if (entry.value.length < 2) continue;
      for (final i in entry.value) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'rewards.json',
          jsonPath: '\$[$i].unlock_book_id',
          message: 'Book ID ${entry.key} has more than one reward; the app '
              'supports exactly one reward per book',
        ));
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.28  Content-file book_id consistency (incl. one file named by several books)
  // ──────────────────────────────────────────────────────────────────
  void _validateContentFileBookIdConsistency(
      ContentState state, List<ValidationIssue> issues) {
    // Every book that names a file must be checked. A Map<file, bookId>
    // keeps only the last writer, so a second book pointing at the same
    // file (with levels tagged for that last id) used to look consistent
    // and books.json would still save — the seeder then inserts the same
    // level PK once per book.
    final refs = <String, List<(int index, int id)>>{};
    for (var i = 0; i < state.books.length; i++) {
      final b = state.books[i];
      refs.putIfAbsent(b.contentFile, () => []).add((i, b.id));
    }

    for (final entry in refs.entries) {
      if (entry.value.length < 2) continue;
      for (final (index, _) in entry.value) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$index].content_file',
          message:
              'content_file "${entry.key}" is referenced by multiple books',
        ));
      }
    }

    for (final entry in state.contentFiles.entries) {
      final contentFileName = entry.key;
      final levels = entry.value;
      final books = refs[contentFileName];
      if (books == null) {
        // This is handled by content file existence check (10.13) — skip here.
        continue;
      }
      for (final (_, expectedBookId) in books) {
        for (var i = 0; i < levels.length; i++) {
          final level = levels[i];
          if (level.bookId != expectedBookId) {
            issues.add(ValidationIssue(
              severity: ValidationSeverity.error,
              sourceFile: 'content/$contentFileName',
              jsonPath: '\$.levels[$i].book_id',
              message:
                  'Level book_id (${level.bookId}) is inconsistent with the '
                  'book (ID $expectedBookId) that references content file '
                  '"$contentFileName"',
            ));
          }
        }
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.8  Series sort_order — sequential starting from 1
  // ──────────────────────────────────────────────────────────────────
  void _validateSeriesSortOrder(
      ContentState state, List<ValidationIssue> issues) {
    if (state.series.isEmpty) return;
    final sorted = [...state.series]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    for (var i = 0; i < sorted.length; i++) {
      if (sorted[i].sortOrder != i + 1) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'series.json',
          jsonPath: '\$',
          message:
              'Series sort_order values are not sequential starting from 1. '
              'Expected ${i + 1} at position $i but got ${sorted[i].sortOrder}',
        ));
        break; // One error per group is sufficient
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.7  Book order within each series — sequential starting from 1
  // ──────────────────────────────────────────────────────────────────
  void _validateBookOrder(ContentState state, List<ValidationIssue> issues) {
    // Group books by series
    final booksBySeries = <int, List<dynamic>>{};
    for (var i = 0; i < state.books.length; i++) {
      final b = state.books[i];
      booksBySeries.putIfAbsent(b.seriesId, () => []).add(b);
    }

    for (final entry in booksBySeries.entries) {
      final seriesId = entry.key;
      final books = entry.value;
      books.sort((a, b) => (a.bookOrder as int).compareTo(b.bookOrder as int));
      for (var i = 0; i < books.length; i++) {
        if (books[i].bookOrder != i + 1) {
          issues.add(ValidationIssue(
            severity: ValidationSeverity.error,
            sourceFile: 'books.json',
            jsonPath: '\$',
            message:
                'book_order values within series $seriesId are not sequential '
                'starting from 1. Expected ${i + 1} at position $i but got '
                '${books[i].bookOrder}',
          ));
          break;
        }
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.6  Level order within each book — sequential starting from 1
  // ──────────────────────────────────────────────────────────────────
  void _validateLevelOrder(ContentState state, List<ValidationIssue> issues) {
    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = [...entry.value]
        ..sort((a, b) => a.levelOrder.compareTo(b.levelOrder));
      for (var i = 0; i < levels.length; i++) {
        if (levels[i].levelOrder != i + 1) {
          issues.add(ValidationIssue(
            severity: ValidationSeverity.error,
            sourceFile: fileName,
            jsonPath: '\$.levels',
            message:
                'level_order values are not sequential starting from 1. '
                'Expected ${i + 1} at position $i but got '
                '${levels[i].levelOrder}',
          ));
          break;
        }
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.9–10.12, 10.18–10.26  Question-level checks
  // ──────────────────────────────────────────────────────────────────
  void _validateQuestions(ContentState state, List<ValidationIssue> issues) {
    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var li = 0; li < levels.length; li++) {
        final level = levels[li];
        for (var qi = 0; qi < level.questions.length; qi++) {
          final qPath = '\$.levels[$li].questions[$qi]';
          for (final v in questionRuleViolations(level.questions[qi])) {
            issues.add(ValidationIssue(
              severity: ValidationSeverity.error,
              sourceFile: fileName,
              jsonPath: '$qPath.${v.field}',
              message: v.message,
            ));
          }
        }
      }
    }
  }

  /// The type-specific rules for a single question (10.9, 10.10, 10.11,
  /// 10.12, 10.18, 10.19, 10.20, 10.21, 10.22, 10.23, 10.24, 10.25, 10.26),
  /// independent of where it sits.
  ///
  /// "Empty" in 10.18, 10.20, 10.21 and 10.26 includes whitespace-only text:
  /// the app renders it as a blank option just the same. Empty options are
  /// never reported as duplicates of each other (10.22–10.24); the
  /// empty-option rules cover them.
  ///
  /// A blank (empty or whitespace-only) option_a, option_b or
  /// correct_option is a missing required field, reported once by
  /// [questionRequiredFieldViolations] (10.17). The rules here skip such a
  /// field instead of restating "it is empty" as a second error (10.9,
  /// 10.11, 10.12, 10.18 and 10.25 would otherwise all fire on it), so this
  /// list alone is incomplete: outside [validateAll], use
  /// [questionViolations], which runs both checks.
  ///
  /// Shared with [BulkImporter] so bulk add cannot accept a question this
  /// validator rejects — such a question blocks auto-save of its whole file.
  static List<QuestionRuleViolation> questionRuleViolations(QuestionModel q) {
    final violations = <QuestionRuleViolation>[];
    void add(String field, String message) =>
        violations.add(QuestionRuleViolation(field, message));
    final correctBlank = q.correctOption.trim().isEmpty;

    // 10.19 — type must be one of the four the app can render. Anything
    // else falls back to multiple choice there and skips every
    // type-specific rule here.
    if (!ValidationRules.validQuestionTypes.contains(q.type)) {
      add(
        'type',
        'Unknown question type "${q.type}" — must be one of '
            '${ValidationRules.validQuestionTypes.join(', ')}',
      );
    }

    // 10.9 — correct_option must be A, B, C, or D. A blank one is 10.17's
    // "required" error: it is missing rather than wrong.
    if (!correctBlank &&
        !ValidationRules.validCorrectOptions.contains(q.correctOption)) {
      add(
        'correct_option',
        'correct_option must be one of A, B, C, D — got '
            '"${q.correctOption}"',
      );
    }

    // 10.18 — correct_option must point at an option that has text.
    // The app maps the letter to an index and renders that option as the
    // right answer; an empty (or whitespace-only) string there is an
    // unpickable answer. Only C and D are checked: a blank option_a or
    // option_b is already a 10.17 required-field error.
    final options = {
      'C': q.optionC,
      'D': q.optionD,
    };
    final answer = options[q.correctOption];
    if (answer != null && answer.trim().isEmpty) {
      add(
        'correct_option',
        'correct_option "${q.correctOption}" points at an empty '
            'option_${q.correctOption.toLowerCase()}',
      );
    }

    const optionFields = ['option_a', 'option_b', 'option_c', 'option_d'];
    final optionValues = [q.optionA, q.optionB, q.optionC, q.optionD];

    // 10.10 — true_false: option_c and option_d must be empty strings
    if (q.type == 'true_false') {
      if (q.optionC.isNotEmpty) {
        add('option_c',
            'true_false question must have empty option_c, got "${q.optionC}"');
      }
      if (q.optionD.isNotEmpty) {
        add('option_d',
            'true_false question must have empty option_d, got "${q.optionD}"');
      }
    }

    // 10.25 — true_false: the app ignores the option text and hard-codes
    // A = true, B = false, so any other text (another language, swapped
    // order, different casing) shows the player something the answer does
    // not mean. A blank option_a/option_b is left to 10.17.
    if (q.type == 'true_false') {
      if (q.optionA.trim().isNotEmpty &&
          q.optionA != ValidationRules.trueFalseOptionA) {
        add(
          'option_a',
          'true_false question must have option_a exactly '
              '"${ValidationRules.trueFalseOptionA}" — got "${q.optionA}"',
        );
      }
      if (q.optionB.trim().isNotEmpty &&
          q.optionB != ValidationRules.trueFalseOptionB) {
        add(
          'option_b',
          'true_false question must have option_b exactly '
              '"${ValidationRules.trueFalseOptionB}" — got "${q.optionB}"',
        );
      }
    }

    // 10.11 — matching: each option must split into exactly one
    // left/right pair. The app renders anything else as "Hata", so a
    // second separator is just as broken as a missing one.
    // 10.26 — matching: both halves of a pair must have text; the app
    // would render a blank card the player has to match.
    // 10.24 — matching: left halves must be distinct, and right halves
    // must be distinct; the app matches pairs by position, so two cards
    // with the same text in one column make the answer a coin flip. A left
    // half may equal another pair's right half (different columns).
    if (q.type == 'matching') {
      // Halves of the well-formed, complete pairs, by option index.
      final lefts = List.filled(optionValues.length, '');
      final rights = List.filled(optionValues.length, '');
      for (var i = 0; i < optionValues.length; i++) {
        final field = optionFields[i];
        final value = optionValues[i];
        // A blank option_a/option_b is a 10.17 required-field error.
        if (i < 2 && value.trim().isEmpty) continue;
        final parts = value.split(ValidationRules.matchingSeparator);
        if (parts.length != 2) {
          add(
            field,
            'matching question option must contain exactly one "|" '
                'separator — got "$value"',
          );
          continue;
        }
        final leftBlank = parts[0].trim().isEmpty;
        final rightBlank = parts[1].trim().isEmpty;
        if (leftBlank || rightBlank) {
          final side = leftBlank && rightBlank
              ? 'both sides are'
              : leftBlank
                  ? 'the left side is'
                  : 'the right side is';
          add(
            field,
            'matching pair $field needs text on both sides of "|" — '
                '$side empty in "$value"',
          );
          continue;
        }
        lefts[i] = parts[0];
        rights[i] = parts[1];
      }
      for (final (column, halves) in [('left', lefts), ('right', rights)]) {
        for (final group
            in duplicateGroups(halves, ValidationRules.matchingHalfMatch)) {
          final first = group.first;
          for (final i in group.skip(1)) {
            add(
              optionFields[i],
              'matching question has a duplicate $column side — '
                  '${optionFields[i]} repeats ${optionFields[first]} '
                  '("${halves[first].trim()}"); $column sides must differ '
                  'even ignoring case',
            );
          }
        }
      }
    }

    // 10.12 — sorting: correct_option must be "A"
    if (q.type == 'sorting' &&
        !correctBlank &&
        q.correctOption != ValidationRules.sortingCorrectOption) {
      add(
        'correct_option',
        'sorting question must have correct_option "A", '
            'got "${q.correctOption}"',
      );
    }

    // 10.21 — multiple_choice: the app always renders four option cards,
    // so an empty or whitespace-only option_c/option_d is a blank answer
    // the player can tap. option_a/option_b are required for every type by
    // the 10.17 required-field check.
    if (q.type == 'multiple_choice') {
      for (final optEntry in {
        'option_c': q.optionC,
        'option_d': q.optionD,
      }.entries) {
        if (optEntry.value.trim().isEmpty) {
          add(
            optEntry.key,
            'multiple_choice question must have four non-empty options — '
                '${optEntry.key} is empty',
          );
        }
      }
    }

    // 10.20 — sorting: the app shuffles all four options and compares
    // the whole list, so an empty item is an unsolvable question.
    if (q.type == 'sorting') {
      for (final optEntry in {
        'option_c': q.optionC,
        'option_d': q.optionD,
      }.entries) {
        if (optEntry.value.trim().isEmpty) {
          add(
            optEntry.key,
            'sorting question must have four non-empty items — '
                '${optEntry.key} is empty',
          );
        }
      }
    }

    // 10.22 — sorting: items must be unique. Items that are equal after
    // trimming look identical to the player, yet the app checks the order
    // by exact string comparison, so the player cannot know which of the
    // twins belongs where. (Exactly equal items would also give the app's
    // reorderable list two equal `ValueKey(item)`s.) Items differing only
    // in case are visibly different, so they are allowed.
    if (q.type == 'sorting') {
      for (final group
          in duplicateGroups(optionValues, ValidationRules.sortingItemMatch)) {
        final first = group.first;
        for (final i in group.skip(1)) {
          add(
            optionFields[i],
            'sorting question has a duplicate item — ${optionFields[i]} '
                'repeats ${optionFields[first]} '
                '("${optionValues[first].trim()}"); every item must be unique',
          );
        }
      }
    }

    // 10.23 — multiple_choice: two options with the same text (ignoring
    // surrounding spaces and Turkish-aware case) make the question
    // ambiguous: the player cannot tell the right card from its twin.
    if (q.type == 'multiple_choice') {
      for (final group in duplicateGroups(
          optionValues, ValidationRules.multipleChoiceOptionMatch)) {
        final first = group.first;
        for (final i in group.skip(1)) {
          add(
            optionFields[i],
            'multiple_choice question has a duplicate option — '
                '${optionFields[i]} repeats ${optionFields[first]} '
                '("${optionValues[first].trim()}"); options must differ '
                'even ignoring case',
          );
        }
      }
    }
    return violations;
  }

  /// Every violation of a single question: the required-field check (10.17)
  /// followed by the type-specific rules ([questionRuleViolations]).
  ///
  /// The rules skip blank required fields so they are reported only once,
  /// which means neither half is complete on its own. Callers that check a
  /// question outside [validateAll] (e.g. [BulkImporter]) must use this.
  static List<QuestionRuleViolation> questionViolations(QuestionModel q) => [
        ...questionRequiredFieldViolations(q),
        ...questionRuleViolations(q),
      ];

  /// Required question fields (part of 10.17): question_text, option_a,
  /// option_b, correct_option. Whitespace-only text counts as empty — the
  /// app renders it as a blank question or option. Shared with
  /// [BulkImporter].
  static List<QuestionRuleViolation> questionRequiredFieldViolations(
      QuestionModel q) {
    return [
      if (q.questionText.trim().isEmpty)
        const QuestionRuleViolation('question_text',
            'Question question_text is required and must not be empty'),
      if (q.optionA.trim().isEmpty)
        const QuestionRuleViolation(
            'option_a', 'Question option_a is required and must not be empty'),
      if (q.optionB.trim().isEmpty)
        const QuestionRuleViolation(
            'option_b', 'Question option_b is required and must not be empty'),
      if (q.correctOption.trim().isEmpty)
        const QuestionRuleViolation('correct_option',
            'Question correct_option is required and must not be empty'),
    ];
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.13  content_file — filename only, must exist in contentFiles map
  // ──────────────────────────────────────────────────────────────────
  void _validateContentFileExistence(
      ContentState state, List<ValidationIssue> issues) {
    for (var i = 0; i < state.books.length; i++) {
      final b = state.books[i];

      // Must be filename only (no path separators)
      if (b.contentFile.contains('/') || b.contentFile.contains('\\')) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$i].content_file',
          message:
              'content_file must be a filename only (no path prefix), '
              'got "${b.contentFile}"',
        ));
      }

      // Must have a corresponding entry in contentFiles
      if (!state.contentFiles.containsKey(b.contentFile)) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$i].content_file',
          message:
              'No content file found for "${b.contentFile}"',
        ));
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.14  asset_image paths must start with "assets/"
  // ──────────────────────────────────────────────────────────────────
  void _validateAssetImages(
      ContentState state, List<ValidationIssue> issues) {
    // Books
    for (var i = 0; i < state.books.length; i++) {
      final b = state.books[i];
      if (b.assetImage.isNotEmpty &&
          !b.assetImage.startsWith(ValidationRules.assetImagePrefix)) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$i].asset_image',
          message:
              'asset_image must start with "assets/", got "${b.assetImage}"',
        ));
      }
    }

    // Levels
    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var i = 0; i < levels.length; i++) {
        final level = levels[i];
        if (level.assetImage != null &&
            level.assetImage!.isNotEmpty &&
            !level.assetImage!.startsWith(ValidationRules.assetImagePrefix)) {
          issues.add(ValidationIssue(
            severity: ValidationSeverity.error,
            sourceFile: fileName,
            jsonPath: '\$.levels[$i].asset_image',
            message:
                'asset_image must start with "assets/", '
                'got "${level.assetImage}"',
          ));
        }
      }
    }

    // Rewards
    for (var i = 0; i < state.rewards.length; i++) {
      final r = state.rewards[i];
      if (r.assetImage.isNotEmpty &&
          !r.assetImage.startsWith(ValidationRules.assetImagePrefix)) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'rewards.json',
          jsonPath: '\$[$i].asset_image',
          message:
              'asset_image must start with "assets/", got "${r.assetImage}"',
        ));
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 10.17  Required fields — non-empty strings
  // ──────────────────────────────────────────────────────────────────
  void _validateRequiredFields(
      ContentState state, List<ValidationIssue> issues) {
    // Series: name
    for (var i = 0; i < state.series.length; i++) {
      final s = state.series[i];
      if (s.name.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'series.json',
          jsonPath: '\$[$i].name',
          message: 'Series name is required and must not be empty',
        ));
      }
    }

    // Books: title, description, content_file
    for (var i = 0; i < state.books.length; i++) {
      final b = state.books[i];
      if (b.title.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$i].title',
          message: 'Book title is required and must not be empty',
        ));
      }
      if (b.description.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$i].description',
          message: 'Book description is required and must not be empty',
        ));
      }
      if (b.contentFile.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'books.json',
          jsonPath: '\$[$i].content_file',
          message: 'Book content_file is required and must not be empty',
        ));
      }
    }

    // Levels: title, category_name
    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var i = 0; i < levels.length; i++) {
        final level = levels[i];
        if (level.title.isEmpty) {
          issues.add(ValidationIssue(
            severity: ValidationSeverity.error,
            sourceFile: fileName,
            jsonPath: '\$.levels[$i].title',
            message: 'Level title is required and must not be empty',
          ));
        }
        if (level.categoryName.isEmpty) {
          issues.add(ValidationIssue(
            severity: ValidationSeverity.error,
            sourceFile: fileName,
            jsonPath: '\$.levels[$i].category_name',
            message: 'Level category_name is required and must not be empty',
          ));
        }
      }
    }

    // Questions: question_text, option_a, option_b, correct_option
    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var li = 0; li < levels.length; li++) {
        final level = levels[li];
        for (var qi = 0; qi < level.questions.length; qi++) {
          final qPath = '\$.levels[$li].questions[$qi]';
          for (final v
              in questionRequiredFieldViolations(level.questions[qi])) {
            issues.add(ValidationIssue(
              severity: ValidationSeverity.error,
              sourceFile: fileName,
              jsonPath: '$qPath.${v.field}',
              message: v.message,
            ));
          }
        }
      }
    }

    // Rewards: title, description, asset_image
    for (var i = 0; i < state.rewards.length; i++) {
      final r = state.rewards[i];
      if (r.title.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'rewards.json',
          jsonPath: '\$[$i].title',
          message: 'Reward title is required and must not be empty',
        ));
      }
      if (r.description.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'rewards.json',
          jsonPath: '\$[$i].description',
          message: 'Reward description is required and must not be empty',
        ));
      }
      if (r.assetImage.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'rewards.json',
          jsonPath: '\$[$i].asset_image',
          message: 'Reward asset_image is required and must not be empty',
        ));
      }
    }

    // Hadiths: text, source
    for (var i = 0; i < state.hadiths.length; i++) {
      final h = state.hadiths[i];
      if (h.text.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'hadiths.json',
          jsonPath: '\$[$i].text',
          message: 'Hadith text is required and must not be empty',
        ));
      }
      if (h.source.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'hadiths.json',
          jsonPath: '\$[$i].source',
          message: 'Hadith source is required and must not be empty',
        ));
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 11.2  Question with empty explanation
  // ──────────────────────────────────────────────────────────────────
  void _validateEmptyExplanation(
      ContentState state, List<ValidationIssue> issues) {
    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var li = 0; li < levels.length; li++) {
        final level = levels[li];
        for (var qi = 0; qi < level.questions.length; qi++) {
          final q = level.questions[qi];
          if (q.explanation == null || q.explanation!.isEmpty) {
            issues.add(ValidationIssue(
              severity: ValidationSeverity.warning,
              sourceFile: fileName,
              jsonPath: '\$.levels[$li].questions[$qi].explanation',
              message: 'Question has an empty explanation',
            ));
          }
        }
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 11.5  Levels without questions, books without levels
  // ──────────────────────────────────────────────────────────────────
  /// In the app, a level with no questions can never be completed, so the
  /// next level, the next book and the book's reward never unlock; a book
  /// with no levels never counts as completed and blocks the books after it.
  ///
  /// Warnings, not errors: a new level is empty until its questions are
  /// added, and an error would block saving the whole content file meanwhile.
  void _validateEmptyLevelsAndBooks(
      ContentState state, List<ValidationIssue> issues) {
    for (final book in state.books) {
      final levels = state.contentFiles[book.contentFile];
      if (levels == null) continue; // content_file existence reports this
      final fileName = 'content/${book.contentFile}';
      if (levels.isEmpty) {
        issues.add(ValidationIssue(
          severity: ValidationSeverity.warning,
          sourceFile: fileName,
          jsonPath: '\$.levels',
          message: 'Book "${book.title}" has no levels: players can never '
              'complete it, so the books after it in the series stay locked',
        ));
      }
      for (var i = 0; i < levels.length; i++) {
        if (levels[i].questions.isNotEmpty) continue;
        issues.add(ValidationIssue(
          severity: ValidationSeverity.warning,
          sourceFile: fileName,
          jsonPath: '\$.levels[$i].questions',
          message: 'Level "${levels[i].title}" has no questions: it can never '
              'be completed, so the levels after it, the next book and the '
              "book's reward stay locked",
        ));
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 11.4  Duplicate question_text after whitespace normalization
  // ──────────────────────────────────────────────────────────────────
  void _validateDuplicateQuestionText(
      ContentState state, List<ValidationIssue> issues) {
    // Collect all questions with their locations
    final questionLocations = <String, List<(String sourceFile, String jsonPath)>>{};

    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var li = 0; li < levels.length; li++) {
        final level = levels[li];
        for (var qi = 0; qi < level.questions.length; qi++) {
          final q = level.questions[qi];
          // Normalize: trim + collapse consecutive whitespace to single space
          final normalized =
              q.questionText.trim().replaceAll(RegExp(r'\s+'), ' ');
          if (normalized.isEmpty) continue;

          final path = '\$.levels[$li].questions[$qi].question_text';
          questionLocations
              .putIfAbsent(normalized, () => [])
              .add((fileName, path));
        }
      }
    }

    // Report duplicates
    for (final entry in questionLocations.entries) {
      if (entry.value.length > 1) {
        for (final (sourceFile, jsonPath) in entry.value) {
          issues.add(ValidationIssue(
            severity: ValidationSeverity.warning,
            sourceFile: sourceFile,
            jsonPath: jsonPath,
            message:
                'Duplicate question text found (${entry.value.length} occurrences): '
                '"${entry.key}"',
          ));
        }
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 11.6  Content file no book names
  // ──────────────────────────────────────────────────────────────────
  /// The mobile app's seeder only reads the content files that books name,
  /// so any other file never reaches players — e.g. a file left on disk
  /// after its book was removed, or one whose levels say they belong to a
  /// book that loads a different file.
  ///
  /// A warning, not an error: the admin tool can fix neither cause (the file
  /// is not reachable from the content tree, and neither a level's book_id
  /// nor a book's content_file is editable), so an error would block ZIP
  /// export and keep the file's auto-save failing for good. One issue per
  /// file; the message names the manual fix.
  ///
  /// Skipped where another rule already reports the root cause:
  /// - the file has levels and none of them names an existing book: 10.2
  ///   reports every such level;
  /// - the file could be the one a misdirected book meant to load: a level
  ///   names a book whose content_file is missing (10.13) or shared with
  ///   another book (multi-reference, 10.28), or the file name matches a
  ///   missing content_file ignoring case and any path prefix (10.13, e.g.
  ///   `Book_1.json` or `content/book_1.json` for `book_1.json`).
  void _validateOrphanContentFiles(
    ContentState state,
    List<ValidationIssue> issues,
  ) {
    final booksByFile = <String, List<BookModel>>{};
    for (final b in state.books) {
      booksByFile.putIfAbsent(b.contentFile, () => []).add(b);
    }
    final booksById = {for (final b in state.books) b.id: b};

    // Books that do not load a file of their own; 10.13 / 10.28 report them.
    final misdirectedBookIds = <int>{};
    final missingNames = <String>{};
    for (final entry in booksByFile.entries) {
      final missing = !state.contentFiles.containsKey(entry.key);
      if (missing) missingNames.add(_baseNameLower(entry.key));
      if (missing || entry.value.length > 1) {
        misdirectedBookIds.addAll(entry.value.map((b) => b.id));
      }
    }

    for (final entry in state.contentFiles.entries) {
      final file = entry.key;
      if (booksByFile.containsKey(file)) continue;
      final levels = entry.value;
      if (missingNames.contains(_baseNameLower(file))) continue;
      if (levels.any((l) => misdirectedBookIds.contains(l.bookId))) continue;

      // Existing books the levels name, in first-mention order.
      final claimed = <int, BookModel>{};
      for (final level in levels) {
        final book = booksById[level.bookId];
        if (book != null) claimed.putIfAbsent(book.id, () => book);
      }
      if (levels.isNotEmpty && claimed.isEmpty) continue;

      final fix =
          'Fix it on disk: delete or rename the file, or set a '
          "book's content_file to \"$file\" in books.json";
      final String message;
      if (levels.isEmpty) {
        message =
            'Content file "$file" has no levels and is named by no '
            'book, so the app never loads it. $fix';
      } else {
        final owners = claimed.values
            .map(
              (b) =>
                  '"${b.title}" (ID ${b.id}), which loads '
                  '"${b.contentFile}"',
            )
            .join('; ');
        final levelCount = levels.length == 1
            ? 'its only level'
            : 'its ${levels.length} levels';
        final bookWord = claimed.length == 1 ? 'book' : 'books';
        message =
            'Content file "$file" is named by no book, so the app '
            'never loads it and players never see $levelCount. Its '
            'levels belong to $bookWord $owners. $fix';
      }
      issues.add(
        ValidationIssue(
          severity: ValidationSeverity.warning,
          sourceFile: 'content/$file',
          jsonPath: '\$',
          message: message,
        ),
      );
    }
  }

  static String _baseNameLower(String path) =>
      path.split(RegExp(r'[/\\]')).last.toLowerCase();

  // ──────────────────────────────────────────────────────────────────
  // 11.7  Level with fewer questions than lives
  // ──────────────────────────────────────────────────────────────────
  /// Stars come only from lives left at the end; a level with fewer
  /// questions than lives cannot be failed, even by answering every
  /// question wrong. Levels without questions are 11.5's.
  void _validateLevelsShorterThanLives(
    ContentState state,
    int lives,
    List<ValidationIssue> issues,
  ) {
    for (final entry in state.contentFiles.entries) {
      final fileName = 'content/${entry.key}';
      final levels = entry.value;
      for (var i = 0; i < levels.length; i++) {
        final count = levels[i].questions.length;
        if (count == 0 || count >= lives) continue;
        issues.add(
          ValidationIssue(
            severity: ValidationSeverity.warning,
            sourceFile: fileName,
            jsonPath: '\$.levels[$i].questions',
            message:
                'Level "${levels[i].title}" has $count question(s) but '
                'players have $lives lives: the level cannot be failed',
          ),
        );
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // 11.8  Book without a reward
  // ──────────────────────────────────────────────────────────────────
  /// Finishing a book with no reward shows no badge. A warning, not an
  /// error: a new book has no reward until one is created for it.
  void _validateBooksWithoutReward(
    ContentState state,
    List<ValidationIssue> issues,
  ) {
    final rewarded = state.rewards.map((r) => r.unlockBookId).toSet();
    for (var i = 0; i < state.books.length; i++) {
      final b = state.books[i];
      if (rewarded.contains(b.id)) continue;
      issues.add(
        ValidationIssue(
          severity: ValidationSeverity.warning,
          sourceFile: 'books.json',
          jsonPath: '\$[$i]',
          message:
              'Book "${b.title}" has no reward: finishing it unlocks no '
              'badge',
        ),
      );
    }
  }
}
