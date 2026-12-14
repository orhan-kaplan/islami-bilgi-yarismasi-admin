import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/multiple_choice_form.dart';

/// The `correct_option` dropdown used to accept an empty option: a question
/// whose answer was a blank option could be saved, ContentValidator 10.18
/// raised an error, and auto-save of the whole content file was blocked.
/// The menu now greys out empty C/D and Save rejects them.
///
/// Since validator rule 10.21, all four options of a multiple_choice question
/// are required (empty or whitespace-only is an error), so the form rejects
/// an empty Option C/D on Save even when it is not the correct answer.
void main() {
  Finder fieldFor(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byType(TextFormField),
      );

  // Option C/D labels may or may not carry the required "*" marker, so match
  // on the label prefix instead of the exact text.
  Finder optionField(String letter) => find.ancestor(
        of: find.textContaining('Option $letter'),
        matching: find.byType(TextFormField),
      );

  Future<QuestionModel?> pumpForm(
    WidgetTester tester, {
    QuestionModel? question,
    void Function(QuestionModel)? onSaved,
  }) async {
    QuestionModel? saved;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: MultipleChoiceForm(
            question: question,
            onSave: (q) {
              saved = q;
              onSaved?.call(q);
            },
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return saved;
  }

  DropdownMenuItem<String> itemFor(WidgetTester tester, String value) {
    final dropdown =
        tester.widget<DropdownButton<String>>(find.byType(DropdownButton<String>));
    return dropdown.items!.firstWhere((item) => item.value == value);
  }

  Future<QuestionModel?> fillAndSave(
    WidgetTester tester, {
    required String optionC,
    required String optionD,
    required String correctOption,
  }) async {
    QuestionModel? saved;
    await pumpForm(tester, onSaved: (q) => saved = q);

    await tester.enterText(fieldFor('Question Text *'), 'Soru metni');
    await tester.enterText(fieldFor('Option A *'), 'A şıkkı');
    await tester.enterText(fieldFor('Option B *'), 'B şıkkı');
    // Always enter the text, so whitespace-only values reach the form too.
    await tester.enterText(optionField('C'), optionC);
    await tester.enterText(optionField('D'), optionD);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(correctOption).last);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Save Question'));
    await tester.pumpAndSettle();

    return saved;
  }

  testWidgets('boş şık doğru cevap menüsünde seçilemez', (tester) async {
    await pumpForm(tester);

    expect(itemFor(tester, 'C').enabled, isFalse);
    expect(itemFor(tester, 'D').enabled, isFalse);
    expect(itemFor(tester, 'A').enabled, isTrue);
    // Neden seçilemediği menüde okunabilmeli.
    expect((itemFor(tester, 'C').child as Text).data, 'C (empty)');
  });

  testWidgets('şık doldurulunca doğru cevap olarak seçilebilir hale gelir',
      (tester) async {
    await pumpForm(tester);

    expect(itemFor(tester, 'C').enabled, isFalse);

    await tester.enterText(optionField('C'), 'C şıkkı');
    await tester.pumpAndSettle();

    expect(itemFor(tester, 'C').enabled, isTrue);
    expect((itemFor(tester, 'C').child as Text).data, 'C');
  });

  testWidgets('boş şıkka işaret eden mevcut kayıt Save ile geçemez',
      (tester) async {
    // Diskten gelmiş bozuk kayıt: correct_option C ama option_c boş.
    QuestionModel? saved;
    await pumpForm(
      tester,
      question: const QuestionModel(
        questionText: 'Soru metni',
        optionA: 'A şıkkı',
        optionB: 'B şıkkı',
        optionC: '',
        optionD: '',
        correctOption: 'C',
        type: 'multiple_choice',
      ),
      onSaved: (q) => saved = q,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Save Question'));
    await tester.pumpAndSettle();

    expect(saved, isNull,
        reason: 'boş şıkka işaret eden correct_option kaydedilmemeli');
    // The dropdown's own message, not the Option C field's "must not be empty"
    // error or the "C (empty)" menu label.
    expect(
      find.text('Option C is empty — pick an option that has text'),
      findsOneWidget,
      reason: 'kullanıcı neden kaydedemediğini görmeli',
    );
  });

  testWidgets('dolu option_c doğru cevap seçilince kaydeder', (tester) async {
    final saved = await fillAndSave(
      tester,
      optionC: 'C şıkkı',
      optionD: 'D şıkkı',
      correctOption: 'C',
    );

    expect(saved, isNotNull);
    expect(saved!.correctOption, 'C');
    expect(saved.optionC, 'C şıkkı');
  });

  // Deliberate spec change (validator rule 10.21): this test used to assert
  // that empty C/D saved fine with the default A. The validator now rejects
  // such a question, so the form must too.
  testWidgets('dört şık da doluyken varsayılan A ile kaydeder',
      (tester) async {
    final saved = await fillAndSave(
      tester,
      optionC: 'C şıkkı',
      optionD: 'D şıkkı',
      correctOption: 'A',
    );

    expect(saved, isNotNull);
    expect(saved!.correctOption, 'A');
    expect(saved.type, 'multiple_choice');
    expect(saved.optionD, 'D şıkkı');
  });

  for (final entry in {
    'boş Option C': ('', 'D şıkkı'),
    'boş Option D': ('C şıkkı', ''),
    'yalnızca boşluk olan Option C': ('   ', 'D şıkkı'),
    'yalnızca boşluk olan Option D': ('C şıkkı', '  '),
  }.entries) {
    testWidgets('${entry.key} ile kayıt reddedilir ve mesaj gösterilir',
        (tester) async {
      final saved = await fillAndSave(
        tester,
        optionC: entry.value.$1,
        optionD: entry.value.$2,
        correctOption: 'A',
      );

      expect(saved, isNull, reason: 'validator 10.21 rejects this question');
      expect(find.textContaining('must not be empty'), findsOneWidget);
    });
  }
}
