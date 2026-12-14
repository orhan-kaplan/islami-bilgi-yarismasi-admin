import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/bulk_importer.dart';

// Bulk add used looser rules than ContentValidator: it accepted questions the
// validator rejects (a matching option with two "|", a sorting question with
// an empty item, a correct_option pointing at an empty option, an empty
// question text). Once added, each one was an error-level issue that blocked
// auto-save of the whole content file until fixed by hand. Bulk add now runs
// the validator's own question rules.

Map<String, dynamic> _q({
  String text = 'Soru?',
  String a = 'A',
  String b = 'B',
  String c = 'C',
  String d = 'D',
  String correct = 'A',
  String type = 'multiple_choice',
}) =>
    {
      'question_text': text,
      'option_a': a,
      'option_b': b,
      'option_c': c,
      'option_d': d,
      'correct_option': correct,
      'explanation': 'e',
      'type': type,
    };

BulkImportResult _parse(List<Map<String, dynamic>> items) =>
    BulkImporter().parse(jsonEncode(items));

void main() {
  test('a matching option with two separators is rejected', () {
    final result = _parse([
      _q(a: 'x|1|2', b: 'y|2', c: 'z|3', d: 'w|4', type: 'matching'),
    ]);
    expect(result.validQuestions, isEmpty);
    expect(result.errors.single.reason, contains('exactly one "|"'));
  });

  test('a sorting question with an empty item is rejected', () {
    final result = _parse([_q(d: '', type: 'sorting')]);
    expect(result.validQuestions, isEmpty);
    expect(result.errors.single.reason, contains('four non-empty items'));
  });

  test('a multiple_choice question with an empty option_c is rejected', () {
    final result = _parse([_q(c: '')]);
    expect(result.validQuestions, isEmpty);
    expect(result.errors.single.reason, contains('four non-empty options'));
  });

  test('a multiple_choice question with a whitespace-only option_d is '
      'rejected', () {
    final result = _parse([_q(d: '  ')]);
    expect(result.validQuestions, isEmpty);
    expect(result.errors.single.reason, contains('four non-empty options'));
  });

  test('a correct_option pointing at an empty option is rejected', () {
    final result = _parse([_q(c: '', correct: 'C')]);
    expect(result.validQuestions, isEmpty);
    expect(result.errors.single.reason, contains('points at an empty'));
  });

  test('an empty question text is rejected', () {
    final result = _parse([_q(text: '')]);
    expect(result.validQuestions, isEmpty);
    expect(result.errors.single.reason, contains('question_text'));
  });

  test('valid questions of every type are still accepted', () {
    final result = _parse([
      _q(),
      _q(type: 'true_false', correct: 'B'),
      _q(a: 'x|1', b: 'y|2', c: 'z|3', d: 'w|4', type: 'matching'),
      _q(type: 'sorting'),
    ]);
    expect(result.errors, isEmpty);
    expect(result.validQuestions, hasLength(4));
  });

  test('the line-based format goes through the same rules', () {
    final result = BulkImporter().parse(
      'Eşleştir\nx|1|2\ny|2\nz|3\nw|4\nA\naçıklama\nmatching',
    );
    expect(result.validQuestions, isEmpty);
    expect(result.errors.single.reason, contains('exactly one "|"'));
  });
}
