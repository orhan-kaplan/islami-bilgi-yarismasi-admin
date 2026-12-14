import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';

// Structural gaps where the validator accepted content that breaks the app:
//  A. sorting items equal after trimming look identical to the player while
//     the app checks the order exactly, so the twins cannot be placed,
//  B. duplicate options / duplicate matching halves make the question
//     ambiguous or unanswerable,
//  C. true_false option_a/option_b must be "Doğru"/"Yanlış" (the app
//     hard-codes A=Doğru, B=Yanlış),
//  D. whitespace-only required fields and half-empty matching pairs.

QuestionModel _q({
  String text = 'Soru?',
  String a = 'A',
  String b = 'B',
  String c = 'C',
  String d = 'D',
  String correct = 'A',
  String type = 'multiple_choice',
}) =>
    QuestionModel(
      id: 1,
      questionText: text,
      optionA: a,
      optionB: b,
      optionC: c,
      optionD: d,
      correctOption: correct,
      type: type,
    );

List<String> _fields(QuestionModel q) => [
      for (final v in ContentValidator.questionRuleViolations(q)) v.field,
    ];

List<String> _requiredFields(QuestionModel q) => [
      for (final v in ContentValidator.questionRequiredFieldViolations(q))
        v.field,
    ];

const _optionFields = {'option_a', 'option_b', 'option_c', 'option_d'};

void main() {
  group('A. sorting items must be unique', () {
    test('two equal items are an error on an option field', () {
      final fields = _fields(_q(type: 'sorting', a: 'Bir', b: 'Bir'));
      expect(fields, isNotEmpty);
      expect(fields.toSet().difference(_optionFields), isEmpty);
    });

    test('items equal only after trimming are an error', () {
      expect(_fields(_q(type: 'sorting', a: 'Bir', c: '  Bir ')), isNotEmpty);
    });

    test('four distinct items pass', () {
      expect(
          _fields(_q(type: 'sorting', a: 'Bir', b: 'İki', c: 'Üç', d: 'Dört')),
          isEmpty);
    });

    test('items that differ only by case are not duplicates for sorting', () {
      // Case variants look different to the player, so their order is
      // knowable; only trimmed-equal items are indistinguishable.
      expect(
          _fields(_q(type: 'sorting', a: 'Bir', b: 'bir', c: 'Üç', d: 'Dört')),
          isEmpty);
    });

    test('the rule does not fire for other types', () {
      expect(_fields(_q(type: 'true_false', a: 'Doğru', b: 'Yanlış', c: '', d: '')),
          isEmpty);
    });
  });

  group('B. no duplicate options', () {
    test('multiple_choice: identical options are an error', () {
      final fields = _fields(_q(a: 'Mekke', b: 'Mekke'));
      expect(fields, isNotEmpty);
      expect(fields.toSet().difference(_optionFields), isEmpty);
    });

    test('multiple_choice: options equal after trim are an error', () {
      expect(_fields(_q(a: 'Mekke', d: ' Mekke  ')), isNotEmpty);
    });

    test('multiple_choice: options equal after case-folding are an error', () {
      expect(_fields(_q(b: 'Medine', c: 'medine')), isNotEmpty);
    });

    // Dart's toLowerCase is not Turkish-aware: 'İ'.toLowerCase() is
    // "i" + U+0307 and 'I' becomes 'i' rather than 'ı'. The rule must fold
    // İ->i and I->ı itself, or these pairs slip through.
    test('multiple_choice: İstanbul and istanbul are duplicates (Turkish İ/i)',
        () {
      expect(_fields(_q(a: 'İstanbul', c: 'istanbul')), isNotEmpty);
    });

    test('multiple_choice: Isparta and ısparta are duplicates (Turkish I/ı)',
        () {
      expect(_fields(_q(a: 'Isparta', c: 'ısparta')), isNotEmpty);
    });

    test('multiple_choice: four distinct options pass', () {
      expect(_fields(_q(a: 'Mekke', b: 'Medine', c: 'Kudüs', d: 'İstanbul')),
          isEmpty);
    });

    test('multiple_choice: options sharing a prefix are not duplicates', () {
      expect(_fields(_q(a: 'Hz. Ali', b: 'Hz. Ali (r.a.)', c: 'Ali', d: 'Hz')),
          isEmpty);
    });

    test('multiple_choice: two empty options are reported as empty, not as '
        'duplicates of each other', () {
      // Only the existing 10.21 empty-option message may appear.
      final messages = [
        for (final v in ContentValidator.questionRuleViolations(_q(c: '', d: '')))
          v.message,
      ];
      expect(messages, isNotEmpty);
      expect(messages.where((m) => m.toLowerCase().contains('duplicate')),
          isEmpty);
    });

    test('true_false: Doğru/Yanlış with empty C/D is not flagged as duplicate',
        () {
      expect(
          _fields(_q(type: 'true_false', a: 'Doğru', b: 'Yanlış', c: '', d: '')),
          isEmpty);
    });

    group('matching', () {
      QuestionModel m(String a, String b, String c, String d) =>
          _q(type: 'matching', a: a, b: b, c: c, d: d);

      test('equal left halves are an error', () {
        final fields = _fields(m('Doğumu | 571', 'Vefatı | 632',
            'Doğumu | 570', 'Evliliği | 25 Yaş'));
        expect(fields, isNotEmpty);
        expect(fields.toSet().difference(_optionFields), isEmpty);
      });

      test('left halves equal after trim are an error', () {
        expect(
            _fields(m('Doğumu | 571', 'Vefatı | 632', ' Doğumu  | 570',
                'Evliliği | 25')),
            isNotEmpty);
      });

      test('equal right halves are an error', () {
        expect(
            _fields(m('Doğumu | 571', 'Vefatı | 632', 'Evliliği | 571',
                'Hicret | 622')),
            isNotEmpty);
      });

      test('four distinct pairs pass', () {
        expect(
            _fields(m('Doğumu | 571', 'Annesinin Vefatı | 6 Yaş',
                'Dedesinin Vefatı | 8 Yaş', 'Evliliği | 25 Yaş')),
            isEmpty);
      });

      test('a left half equal to another pair\'s right half is allowed', () {
        // Lefts and rights are separate columns; only same-column repeats
        // are ambiguous.
        expect(_fields(m('1 | 2', '2 | 3', '3 | 4', '4 | 5')), isEmpty);
      });
    });
  });

  group('C. true_false option text', () {
    QuestionModel tf(String a, String b, {String correct = 'A'}) => _q(
        type: 'true_false', a: a, b: b, c: '', d: '', correct: correct);

    test('Doğru / Yanlış passes', () {
      expect(_fields(tf('Doğru', 'Yanlış')), isEmpty);
    });

    test('English True / False is an error on option_a and option_b', () {
      expect(_fields(tf('True', 'False')), containsAll(['option_a', 'option_b']));
    });

    test('swapped Yanlış / Doğru is an error', () {
      expect(_fields(tf('Yanlış', 'Doğru')), containsAll(['option_a', 'option_b']));
    });

    test('only option_b wrong reports only option_b', () {
      expect(_fields(tf('Doğru', 'Hayır')), ['option_b']);
    });

    test('wrong casing (doğru) is an error', () {
      expect(_fields(tf('doğru', 'Yanlış')), contains('option_a'));
    });

    test('the text rule does not apply to other types', () {
      expect(_fields(_q(a: 'True', b: 'False')), isEmpty);
    });
  });

  group('D. whitespace and half-empty pairs', () {
    test('whitespace-only question_text is a missing required field', () {
      expect(_requiredFields(_q(text: '   ')), contains('question_text'));
    });

    test('whitespace-only option_a is a missing required field', () {
      expect(_requiredFields(_q(a: '  \t')), contains('option_a'));
    });

    test('whitespace-only option_b is a missing required field', () {
      expect(_requiredFields(_q(b: ' ')), contains('option_b'));
    });

    test('whitespace-only correct_option is a missing required field', () {
      expect(_requiredFields(_q(correct: ' ')), contains('correct_option'));
    });

    test('non-blank required fields pass', () {
      expect(_requiredFields(_q()), isEmpty);
    });

    test('matching: empty right half ("X | ") is an error on that option', () {
      expect(
          _fields(_q(
              type: 'matching', a: 'X | ', b: 'Y | 2', c: 'Z | 3', d: 'W | 4')),
          contains('option_a'));
    });

    test('matching: empty left half (" | 1") is an error on that option', () {
      expect(
          _fields(_q(
              type: 'matching', a: 'X | 1', b: ' | 2', c: 'Z | 3', d: 'W | 4')),
          contains('option_b'));
    });

    test('matching: whitespace-only half is an error', () {
      expect(
          _fields(_q(
              type: 'matching', a: 'X | 1', b: 'Y | 2', c: 'Z |    ', d: 'W | 4')),
          contains('option_c'));
    });

    test('matching: complete pairs with and without spaces pass', () {
      expect(
          _fields(_q(
              type: 'matching', a: 'X|1', b: 'Y | 2', c: 'Z |3', d: 'W| 4')),
          isEmpty);
    });
  });
}
