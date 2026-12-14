import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/bulk_importer.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';

// A blank option_a is a required-field violation (10.17) and the rule checks
// deliberately skip it, so a caller that runs only one of the two checks
// misses errors. `questionViolations` is the single entry point that runs
// both.

QuestionModel _q({
  String text = 'Soru?',
  String a = 'A',
  String b = 'B',
  String c = 'C',
  String d = 'D',
}) => QuestionModel(
  questionText: text,
  optionA: a,
  optionB: b,
  optionC: c,
  optionD: d,
  correctOption: 'A',
);

void main() {
  test('questionViolations returns required-field and rule violations '
      'together', () {
    // blank option_a -> 10.17; option_d repeats option_c -> 10.23.
    final fields = ContentValidator.questionViolations(
      _q(a: '', d: 'C'),
    ).map((v) => '${v.field}: ${v.message}').toList();

    expect(fields, hasLength(2));
    expect(
      fields.any((f) => f.startsWith('option_a:') && f.contains('required')),
      isTrue,
    );
    expect(
      fields.any(
        (f) => f.startsWith('option_d:') && f.contains('duplicate option'),
      ),
      isTrue,
    );
  });

  test('questionViolations is empty for a valid question', () {
    expect(ContentValidator.questionViolations(_q()), isEmpty);
  });

  test('bulk import rejects a blank question_text with the 10.17 reason and '
      'also reports rule violations of the same item', () {
    final result = BulkImporter().parse(
      jsonEncode([
        {
          'question_text': '  ',
          'option_a': 'A',
          'option_b': 'B',
          'option_c': 'C',
          'option_d': 'C',
          'correct_option': 'A',
          'explanation': 'e',
          'type': 'multiple_choice',
        },
      ]),
    );

    expect(result.validQuestions, isEmpty);
    expect(
      result.errors.single.reason,
      contains('question_text is required and must not be empty'),
    );
    expect(result.errors.single.reason, contains('duplicate option'));
  });
}
