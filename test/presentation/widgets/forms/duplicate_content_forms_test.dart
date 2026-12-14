import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/matching_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/multiple_choice_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/sorting_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/true_false_form.dart';

/// ContentValidator rejects duplicate sorting items, duplicate
/// multiple-choice options and duplicate matching halves. An error-level issue
/// blocks auto-save of the whole book file, so the forms must refuse to hand
/// such a question to `onSave` instead of letting the user create it.
///
/// Positive cases also check, through the validator itself, that whatever the
/// form emits has no rule violations.
///
/// TrueFalseForm has no option inputs — it writes the fixed "Doğru"/"Yanlış"
/// texts — so it only gets the positive check: what it saves must pass
/// 10.25 (and every other question rule).
void main() {
  Future<void> pump(WidgetTester tester, Widget form) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: form)),
    ));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byType(TextFormField),
      );

  Future<void> save(WidgetTester tester) async {
    final button = find.widgetWithText(FilledButton, 'Save Question');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  void expectClean(QuestionModel? saved) {
    expect(saved, isNotNull);
    // Both halves of the per-question check, as BulkImporter and
    // validateAll run them: a blank required field is reported only by the
    // required-field half.
    expect(ContentValidator.questionRequiredFieldViolations(saved!), isEmpty);
    expect(ContentValidator.questionRuleViolations(saved), isEmpty);
  }

  group('SortingForm', () {
    Future<QuestionModel?> run(WidgetTester tester, List<String> items) async {
      QuestionModel? saved;
      await pump(tester, SortingForm(onSave: (q) => saved = q));
      await tester.enterText(field('Question Text *'), 'Sırala');
      const labels = [
        '1st Item (Option A) *',
        '2nd Item (Option B) *',
        '3rd Item (Option C) *',
        '4th Item (Option D) *',
      ];
      for (var i = 0; i < 4; i++) {
        await tester.enterText(field(labels[i]), items[i]);
      }
      await save(tester);
      return saved;
    }

    testWidgets('rejects two identical items', (tester) async {
      expect(await run(tester, ['Bir', 'İki', 'Bir', 'Dört']), isNull);
    });

    testWidgets('rejects items that are identical after trimming',
        (tester) async {
      expect(await run(tester, ['Bir', 'İki', '  Bir ', 'Dört']), isNull);
    });

    testWidgets('saves four distinct items', (tester) async {
      expectClean(await run(tester, ['Bir', 'İki', 'Üç', 'Dört']));
    });
  });

  group('MultipleChoiceForm', () {
    Future<QuestionModel?> run(
        WidgetTester tester, List<String> options) async {
      QuestionModel? saved;
      await pump(tester, MultipleChoiceForm(onSave: (q) => saved = q));
      await tester.enterText(field('Question Text *'), 'Soru');
      const labels = ['Option A *', 'Option B *', 'Option C *', 'Option D *'];
      for (var i = 0; i < 4; i++) {
        await tester.enterText(field(labels[i]), options[i]);
      }
      await tester.pumpAndSettle();
      await save(tester);
      return saved;
    }

    testWidgets('rejects two identical options', (tester) async {
      expect(await run(tester, ['Mekke', 'Medine', 'Mekke', 'Kudüs']), isNull);
    });

    testWidgets('rejects options that differ only by case', (tester) async {
      expect(await run(tester, ['Mekke', 'Medine', 'Kudüs', 'MEKKE']), isNull);
    });

    testWidgets('rejects İstanbul next to istanbul', (tester) async {
      expect(await run(tester, ['İstanbul', 'Medine', 'Kudüs', 'istanbul']),
          isNull);
    });

    testWidgets('saves four distinct options', (tester) async {
      expectClean(await run(tester, ['Mekke', 'Medine', 'Kudüs', 'İstanbul']));
    });
  });

  group('MatchingForm', () {
    Future<QuestionModel?> run(
      WidgetTester tester,
      List<(String, String)> pairs,
    ) async {
      QuestionModel? saved;
      await pump(tester, MatchingForm(onSave: (q) => saved = q));
      await tester.enterText(field('Question Text *'), 'Eşleştir');
      const names = ['Pair A', 'Pair B', 'Pair C', 'Pair D'];
      for (var i = 0; i < 4; i++) {
        await tester.enterText(field('${names[i]} - Left'), pairs[i].$1);
        await tester.enterText(field('${names[i]} - Right'), pairs[i].$2);
      }
      await save(tester);
      return saved;
    }

    testWidgets('rejects two pairs with the same left half', (tester) async {
      expect(
          await run(tester, [
            ('Doğumu', '571'),
            ('Vefatı', '632'),
            ('Doğumu', '570'),
            ('Hicret', '622'),
          ]),
          isNull);
    });

    testWidgets('rejects two pairs with the same right half', (tester) async {
      expect(
          await run(tester, [
            ('Doğumu', '571'),
            ('Vefatı', '632'),
            ('Evliliği', '571'),
            ('Hicret', '622'),
          ]),
          isNull);
    });

    testWidgets('saves four distinct pairs', (tester) async {
      expectClean(await run(tester, [
        ('Doğumu', '571'),
        ('Vefatı', '632'),
        ('Evliliği', '595'),
        ('Hicret', '622'),
      ]));
    });

    testWidgets('refuses an empty right half (already guarded by the form)',
        (tester) async {
      expect(
          await run(tester, [
            ('Doğumu', ''),
            ('Vefatı', '632'),
            ('Evliliği', '595'),
            ('Hicret', '622'),
          ]),
          isNull);
    });

    testWidgets('refuses a whitespace-only left half (already guarded by the '
        'form)', (tester) async {
      expect(
          await run(tester, [
            ('Doğumu', '571'),
            ('   ', '632'),
            ('Evliliği', '595'),
            ('Hicret', '622'),
          ]),
          isNull);
    });
  });

  group('TrueFalseForm', () {
    for (final (answer, label) in [('A', 'A - Doğru'), ('B', 'B - Yanlış')]) {
      testWidgets('saving with answer $answer gives a question the validator '
          'accepts', (tester) async {
        QuestionModel? saved;
        await pump(tester, TrueFalseForm(onSave: (q) => saved = q));
        await tester.enterText(field('Question Text *'), 'Kâbe Mekke\'dedir.');
        if (answer == 'B') {
          await tester.tap(find.text('A - Doğru'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label).last);
          await tester.pumpAndSettle();
        }
        await save(tester);

        expectClean(saved);
        expect(saved!.type, 'true_false');
        expect(saved!.correctOption, answer);
      });
    }
  });
}
