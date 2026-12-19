import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/question_form.dart';

// A3 for question forms: a new model instance of the same question only
// refreshes the fields it changed and the user left alone; a different
// question (the explorer keys question forms by index) resets the form.

void main() {
  const question = QuestionModel(
    id: 7,
    questionText: 'Original question',
    optionA: 'a',
    optionB: 'b',
    optionC: 'c',
    optionD: 'd',
    correctOption: 'A',
    explanation: 'Old explanation',
    type: 'multiple_choice',
  );

  late ValueNotifier<QuestionModel> model;

  Future<ProviderContainer> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    model = ValueNotifier(question);
    await tester.pumpWidget(ProviderScope(
      overrides: [isServerConnectedProvider.overrideWithValue(false)],
      child: MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<QuestionModel>(
            valueListenable: model,
            builder: (_, q, _) => QuestionForm(question: q, onSave: (_) {}),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  testWidgets('same question: an unsaved edit survives, a changed field follows',
      (tester) async {
    final container = await pump(tester);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Original question'), 'My edit');
    await tester.pump();

    model.value = question.copyWith(explanation: () => 'New explanation');
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, 'My edit'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'New explanation'),
        findsOneWidget);
    expect(container.read(formDraftDirtyProvider), isTrue);
  });

  testWidgets('a different question resets every field', (tester) async {
    await pump(tester);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Original question'), 'My edit');
    await tester.pump();

    model.value = question.copyWith(id: 8, questionText: 'Other question');
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, 'Other question'),
        findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'My edit'), findsNothing);
  });
}
