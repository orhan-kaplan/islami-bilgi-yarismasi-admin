import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/content_explorer_screen.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/edit_panel.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/json_preview_panel.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/tree_panel.dart';

void main() {
  const data = ContentState(
    series: [
      SeriesModel(
        id: 1,
        name: 'Seri',
        sortOrder: 1,
        isLocked: false,
        iconEmoji: 'S',
      ),
    ],
    books: [
      BookModel(
        id: 2,
        title: 'Mekke Dönemi',
        description: 'D',
        assetImage: '',
        bookOrder: 1,
        seriesId: 1,
        contentFile: 'book_2.json',
      ),
    ],
    contentFiles: {
      'book_2.json': [
        LevelModel(
          id: 3,
          bookId: 2,
          categoryName: 'Mekke',
          levelOrder: 1,
          title: 'Gençlik Yılları ve Evlilik',
          unlockScore: 0,
          questions: [
            QuestionModel(
              id: 15,
              questionText: 'My question',
              optionA: 'A',
              optionB: 'B',
              optionC: '',
              optionD: '',
              correctOption: 'A',
              type: 'true_false',
            ),
          ],
        ),
      ],
    },
    rewards: [],
    hadiths: [],
  );

  Future<ProviderContainer> pump(WidgetTester t, double width) async {
    await t.binding.setSurfaceSize(Size(width, 740));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          isServerConnectedProvider.overrideWithValue(false),
          contentStateProvider.overrideWith((ref) => ContentNotifier(data)),
        ],
        child: const MaterialApp(home: Scaffold(body: ContentExplorerScreen())),
      ),
    );
    await t.pumpAndSettle();
    return ProviderScope.containerOf(
      t.element(find.byType(ContentExplorerScreen)),
    );
  }

  Future<void> tap(WidgetTester t, String tooltip) async {
    await t.tap(find.byTooltip(tooltip));
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pumpAndSettle();
  }

  testWidgets('820px with a rail keeps useful widths when preview opens', (
    t,
  ) async {
    await pump(t, 740);
    await t.enterText(find.byType(TextField).first, 'Mekke');
    await t.pumpAndSettle();
    await t.tap(find.text('Mekke Dönemi'));
    await t.pumpAndSettle();
    await tap(t, 'Toggle JSON Preview');
    expect(find.byType(TreePanel), findsNothing);
    expect(
      t.getSize(find.byType(JsonPreviewPanel)).width,
      greaterThanOrEqualTo(280),
    );
    expect(t.getSize(find.byType(EditPanel)).width, greaterThanOrEqualTo(360));
    await tap(t, 'Toggle JSON Preview');
    expect(t.getSize(find.byType(TreePanel)).width, greaterThanOrEqualTo(280));
    await tap(t, 'Hide content tree');
    expect(t.getSize(find.byType(EditPanel)).width, 740);
    await tap(t, 'Show content tree');
    expect(
      find.descendant(
        of: find.byType(TreePanel),
        matching: find.text('Mekke Dönemi'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'single-pane mode retains the draft across tree, JSON and resize',
    (t) async {
      final c = await pump(t, 390);
      expect(t.getSize(find.byType(TreePanel)).width, 390);
      await t.tap(find.text('Seri'));
      await t.pumpAndSettle();
      expect(find.byType(TreePanel), findsNothing);
      await t.enterText(find.widgetWithText(TextFormField, 'Seri'), 'Draft');
      await t.pumpAndSettle();
      await tap(t, 'Toggle JSON Preview');
      expect(t.getSize(find.byType(JsonPreviewPanel)).width, 390);
      await tap(t, 'Show content tree');
      expect(find.byType(JsonPreviewPanel), findsNothing);
      await t.tap(find.text('Seri'));
      await t.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Draft'), findsOneWidget);
      await t.binding.setSurfaceSize(const Size(1380, 740));
      await t.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Draft'), findsOneWidget);
      expect(c.read(contentStateProvider).series.single.name, 'Seri');
    },
  );

  testWidgets(
    'arrow traversal skips add buttons, expands and edits with Enter',
    (t) async {
      final c = await pump(t, 1100);
      await t.tap(find.byType(TextField).first);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(
        find.descendant(
          of: find.byType(TreePanel),
          matching: find.text('Mekke Dönemi'),
        ),
        findsOneWidget,
      );
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.enter);
      expect((c.read(explorerSelectionProvider) as SelectedBook).bookId, 2);
      expect(find.text('Gençlik Yılları ve Evlilik'), findsNothing);
      await press(t, LogicalKeyboardKey.arrowRight);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowRight);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.enter);
      expect(
        (c.read(explorerSelectionProvider) as SelectedQuestion).levelId,
        3,
      );
      await press(t, LogicalKeyboardKey.arrowUp);
      await press(t, LogicalKeyboardKey.arrowLeft);
      expect(
        find.descendant(
          of: find.byType(TreePanel),
          matching: find.text('My question'),
        ),
        findsNothing,
      );
      await press(t, LogicalKeyboardKey.enter);
      expect((c.read(explorerSelectionProvider) as SelectedLevel).levelId, 3);
    },
  );

  testWidgets(
    'Enter submits a fresh query before debounce and edits the match',
    (t) async {
      final c = await pump(t, 1100);
      await t.enterText(find.byType(TextField).first, 'Mekke');
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'question');
      await press(t, LogicalKeyboardKey.enter);
      expect(
        (c.read(explorerSelectionProvider) as SelectedQuestion).questionIndex,
        0,
      );
      expect(find.text('Edit Question'), findsOneWidget);
    },
  );

  for (final viaDown in [false, true]) {
    testWidgets(
      'resubmitting collapsed results with ${viaDown ? "Down" : "Enter"} opens the matching question',
      (t) async {
        final c = await pump(t, 1100);
        final search = find.byType(TextField).first;
        await t.enterText(search, 'question');
        await t.pumpAndSettle();
        final question = find.descendant(
          of: find.byType(TreePanel),
          matching: find.text('My question'),
        );
        expect(question, findsOneWidget);
        await t.tap(find.byIcon(Icons.expand_more).first);
        await t.pumpAndSettle();
        expect(question, findsNothing);
        await t.tap(search);
        if (viaDown) await press(t, LogicalKeyboardKey.arrowDown);
        await press(t, LogicalKeyboardKey.enter);
        expect(
          c.read(explorerSelectionProvider),
          isA<SelectedQuestion>()
              .having((q) => q.levelId, 'level', 3)
              .having((q) => q.questionIndex, 'question', 0),
        );
        expect(question, findsOneWidget);
        expect(find.text('Edit Question'), findsOneWidget);
      },
    );
  }

  testWidgets('down from search focuses a match, left returns to parent', (
    t,
  ) async {
    final c = await pump(t, 1100);
    await t.enterText(find.byType(TextField).first, 'question');
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.arrowLeft);
    await press(t, LogicalKeyboardKey.enter);
    expect((c.read(explorerSelectionProvider) as SelectedLevel).levelId, 3);
    expect(
      find.descendant(
        of: find.byType(TreePanel),
        matching: find.text('My question'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('question actions stay usable on phone and alongside JSON', (
    t,
  ) async {
    await pump(t, 279);
    await t.enterText(find.byType(TextField).first, 'question');
    await press(t, LogicalKeyboardKey.enter);
    expect(find.byTooltip('Delete question').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.binding.setSurfaceSize(const Size(610, 750));
    await t.pumpAndSettle();
    await tap(t, 'Toggle JSON Preview');
    expect(find.byTooltip('Preview').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'tab into series then Enter opens the editor and preserves expansion',
    (t) async {
      final c = await pump(t, 1100);
      await t.tap(find.byType(TextField).first);
      await press(t, LogicalKeyboardKey.tab);
      await press(t, LogicalKeyboardKey.tab);
      await press(t, LogicalKeyboardKey.enter);
      expect((c.read(explorerSelectionProvider) as SelectedSeries).seriesId, 1);
      expect(find.text('Mekke Dönemi'), findsNothing);
    },
  );

  testWidgets('overview opens directly from the compact tree', (t) async {
    await pump(t, 390);
    await tap(t, 'Show Explorer overview');
    expect(find.text('New series'), findsOneWidget);
    expect(find.byType(TreePanel), findsNothing);
    await tap(t, 'Show content tree');
    expect(find.text('Seri'), findsOneWidget);
  });
}
