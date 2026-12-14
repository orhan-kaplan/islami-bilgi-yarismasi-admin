import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/matching_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/multiple_choice_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/sorting_form.dart';

/// The duplicate checks in the question forms (validator rules 10.22-10.24)
/// must tell the user *which* fields collide: every colliding field shows an
/// error naming the others, and unrelated fields show none.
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

  String? errorOf(WidgetTester tester, String label) =>
      tester.state<FormFieldState<String>>(field(label)).errorText;

  Future<void> save(WidgetTester tester) async {
    final button = find.widgetWithText(FilledButton, 'Save Question');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('SortingForm names both colliding items', (tester) async {
    await pump(tester, SortingForm(onSave: (_) {}));
    await tester.enterText(field('Question Text *'), 'Sırala');
    const labels = [
      '1st Item (Option A) *',
      '2nd Item (Option B) *',
      '3rd Item (Option C) *',
      '4th Item (Option D) *',
    ];
    const items = ['Bir', 'İki', 'Bir', 'Dört'];
    for (var i = 0; i < 4; i++) {
      await tester.enterText(field(labels[i]), items[i]);
    }
    await save(tester);

    expect(errorOf(tester, labels[0]),
        'Same item as Option C — every item must be unique');
    expect(errorOf(tester, labels[2]),
        'Same item as Option A — every item must be unique');
    expect(errorOf(tester, labels[1]), isNull);
    expect(errorOf(tester, labels[3]), isNull);
  });

  testWidgets('MultipleChoiceForm names every option of a case-folded group',
      (tester) async {
    await pump(tester, MultipleChoiceForm(onSave: (_) {}));
    await tester.enterText(field('Question Text *'), 'Soru');
    const labels = ['Option A *', 'Option B *', 'Option C *', 'Option D *'];
    const options = ['Isparta', 'ISPARTA', 'Kudüs', 'ısparta'];
    for (var i = 0; i < 4; i++) {
      await tester.enterText(field(labels[i]), options[i]);
    }
    await save(tester);

    expect(errorOf(tester, labels[0]),
        'Same as Option B, Option D (ignoring case) — options must differ');
    expect(errorOf(tester, labels[3]),
        'Same as Option A, Option B (ignoring case) — options must differ');
    expect(errorOf(tester, labels[2]), isNull);
  });

  testWidgets('MatchingForm flags a repeated right half only in its column',
      (tester) async {
    await pump(tester, MatchingForm(onSave: (_) {}));
    await tester.enterText(field('Question Text *'), 'Eşleştir');
    const pairs = [('Doğumu', '571'), ('Vefatı', '632'), ('571', '571 ')];
    const names = ['Pair A', 'Pair B', 'Pair C'];
    for (var i = 0; i < 3; i++) {
      await tester.enterText(field('${names[i]} - Left'), pairs[i].$1);
      await tester.enterText(field('${names[i]} - Right'), pairs[i].$2);
    }
    await tester.enterText(field('Pair D - Left'), 'Hicret');
    await tester.enterText(field('Pair D - Right'), '622');
    await save(tester);

    expect(errorOf(tester, 'Pair A - Right'), 'Same as Pair C');
    expect(errorOf(tester, 'Pair C - Right'), 'Same as Pair A');
    // "571" on the left of Pair C is in the other column: not a duplicate.
    expect(errorOf(tester, 'Pair C - Left'), isNull);
  });
}
