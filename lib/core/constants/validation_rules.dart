import '../utils/text_comparison.dart';

/// Validation constants used by [ContentValidator].
///
/// Centralizes magic values so that both the validator and the UI
/// reference the same source of truth.
class ValidationRules {
  ValidationRules._();

  /// Valid values for [QuestionModel.correctOption].
  static const validCorrectOptions = {'A', 'B', 'C', 'D'};

  /// Valid values for [QuestionModel.correctOption] when type is `true_false`.
  static const validTrueFalseCorrectOptions = {'A', 'B'};

  /// Recognised question types.
  static const validQuestionTypes = {
    'multiple_choice',
    'true_false',
    'matching',
    'sorting',
  };

  /// The separator expected inside each option of a `matching` question.
  static const matchingSeparator = '|';

  /// The only valid `correct_option` for `sorting` questions.
  static const sortingCorrectOption = 'A';

  /// The exact `option_a` / `option_b` text of a `true_false` question. The
  /// mobile app hard-codes A = true and B = false.
  static const trueFalseOptionA = 'Doğru';
  static const trueFalseOptionB = 'Yanlış';

  /// How `sorting` items are compared for duplicates. Items equal after
  /// trimming look identical to the player, while the app checks the order
  /// by exact string comparison — so the player cannot tell which twin goes
  /// where. Items differing only in case look different and are allowed.
  static const sortingItemMatch = TextMatch.exact;

  /// How `multiple_choice` options are compared for duplicates: two options
  /// a player cannot tell apart make the question ambiguous, whatever their
  /// casing.
  static const multipleChoiceOptionMatch = TextMatch.turkishCaseInsensitive;

  /// How the left (and, separately, the right) halves of `matching` pairs
  /// are compared for duplicates — same reasoning as
  /// [multipleChoiceOptionMatch].
  static const matchingHalfMatch = TextMatch.turkishCaseInsensitive;

  /// Required prefix for asset image paths.
  static const assetImagePrefix = 'assets/';
}
