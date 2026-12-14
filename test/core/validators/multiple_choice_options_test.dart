import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';

// The app renders every multiple-choice question as four option cards. An
// empty option_c/option_d became a blank card the player could tap (and
// lose a life on), yet the validator accepted it.
QuestionModel _mc({String c = 'C', String d = 'D'}) => QuestionModel(
      id: 1,
      questionText: 'Soru?',
      optionA: 'A',
      optionB: 'B',
      optionC: c,
      optionD: d,
      correctOption: 'A',
    );

List<String> _fields(QuestionModel q) => [
      for (final v in ContentValidator.questionRuleViolations(q)) v.field,
    ];

void main() {
  test('a multiple-choice question needs text in all four options', () {
    expect(_fields(_mc(c: '')), contains('option_c'));
    expect(_fields(_mc(d: '')), contains('option_d'));
    expect(_fields(_mc(c: '', d: '')), containsAll(['option_c', 'option_d']));
  });

  test('a complete multiple-choice question passes', () {
    expect(_fields(_mc()), isEmpty);
  });

  test('the multiple_choice four-options rule does not fire for true_false', () {
    // A valid true_false question: the app's fixed texts (rule 10.25) and
    // empty option_c/option_d (rule 10.10).
    final tf = _mc(c: '', d: '').copyWith(
        type: 'true_false', optionA: 'Doğru', optionB: 'Yanlış');
    expect(_fields(tf), isEmpty);
  });
}
