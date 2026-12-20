import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/hadith_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/reward_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/validation_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/inline_image_picker.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/content_explorer_screen.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/edit_panel.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/recent_edits.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/tree_panel.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/validation/validation_report_screen.dart';

/// Explorer layout kusurları:
/// - tree (200-600) + sabit 300px JSON paneli dar pencerede EditPanel'i birkaç
///   piksele indiriyordu (form padding'i tek başına 32px),
/// - Bulk Add dialog'u sabit 700x500 içerikle küçük pencerede taşıyordu ve
///   onaydan sonra hiçbir geri bildirim vermiyordu,
/// - JSON paneli create seçimlerinde "Item not found" diyordu ve uzun satırlar
///   yatay olarak erişilemiyordu.
void main() {
  const series = SeriesModel(
    id: 1,
    name: 'Seri',
    sortOrder: 1,
    isLocked: false,
    iconEmoji: '📗',
  );

  const book = BookModel(
    id: 7,
    title: 'Kitap',
    description: 'Açıklama',
    assetImage: 'assets/images/book_7/book_7.webp',
    bookOrder: 1,
    seriesId: 1,
    contentFile: 'book_7.json',
  );

  const level = LevelModel(
    id: 1,
    bookId: 7,
    categoryName: 'Mekke',
    levelOrder: 1,
    title: 'Bölüm',
    unlockScore: 0,
    assetImage:
        'assets/images/book_7/very_long_unbroken_level_cover_file_name_for_horizontal_overflow_check.webp',
    questions: [],
  );

  ContentState state() => const ContentState(
    series: [series],
    books: [book],
    contentFiles: {
      'book_7.json': [level],
    },
    rewards: [],
    hadiths: [],
  );

  Future<ProviderContainer> pumpExplorer(
    WidgetTester tester, {
    required Size surface,
    ContentState? initial,
  }) async {
    await tester.binding.setSurfaceSize(surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isServerConnectedProvider.overrideWithValue(false),
          contentStateProvider.overrideWith(
            (ref) => ContentNotifier(initial ?? state()),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: ContentExplorerScreen())),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField).first, query);
    await tester.pumpAndSettle();
  }

  Future<void> selectLevel(WidgetTester tester) async {
    // Sorgu tam başlık olmasın: find.text arama kutusuyla çakışmasın.
    await search(tester, 'Böl');
    await tester.tap(find.text('Bölüm'));
    await tester.pumpAndSettle();
  }

  Future<void> toggleJsonPreview(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Toggle JSON Preview'));
    await tester.pumpAndSettle();
  }

  const targetQuestion = QuestionModel(
    id: 713,
    questionText: 'A uniquely identifiable question with enough words to wrap',
    optionA: 'A',
    optionB: 'B',
    optionC: '',
    optionD: '',
    correctOption: 'B',
    type: 'true_false',
  );

  ContentState withQuestions([QuestionModel second = targetQuestion]) =>
      state().copyWith(
        contentFiles: {
          book.contentFile: [
            level.copyWith(
              id: 405,
              questions: [
                targetQuestion.copyWith(
                  id: 712,
                  questionText: 'First question',
                ),
                second,
              ],
            ),
          ],
        },
      );

  Future<void> pumpValidation(
    WidgetTester tester,
    List<ValidationIssue> issues, {
    BookModel? selectedBook,
    QuestionModel question = targetQuestion,
  }) async {
    final sample = withQuestions(question).copyWith(
      books: [selectedBook ?? book],
      hadiths: const [
        HadithModel(text: 'First item', source: 'source'),
        HadithModel(text: 'Second item', source: ''),
      ],
      rewards: const [
        RewardModel(
          title: 'Example reward',
          description: '',
          assetImage: '',
          unlockBookId: 7,
        ),
      ],
    );
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const ValidationReportScreen()),
        GoRoute(
          path: '/explorer',
          builder: (_, _) => const Scaffold(body: ContentExplorerScreen()),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isServerConnectedProvider.overrideWithValue(false),
          contentStateProvider.overrideWith((ref) => ContentNotifier(sample)),
          allValidationResultsProvider.overrideWithValue(issues),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final entry in [
    ('hadiths.json', r'$[1].source', 'Edit hadith', 'Second item'),
    ('rewards.json', r'$[0].description', 'Edit reward', 'Example reward'),
  ]) {
    testWidgets('validation opens the indexed record in ${entry.$1}', (
      tester,
    ) async {
      await pumpValidation(tester, [
        ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: entry.$1,
          jsonPath: entry.$2,
          message: 'Required field',
        ),
      ]);
      await tester.tap(find.byTooltip(entry.$3));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, entry.$4), findsOneWidget);
    });
  }

  testWidgets('a stale series reference can be corrected from validation', (
    tester,
  ) async {
    await pumpValidation(tester, const [
      ValidationIssue(
        severity: ValidationSeverity.error,
        sourceFile: 'books.json',
        jsonPath: r'$[0].series_id',
        message: 'Missing series',
      ),
    ], selectedBook: book.copyWith(seriesId: 777));
    await tester.tap(find.byTooltip('Edit in Explorer'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Book'), findsOneWidget);
    final dropdown = find.byType(DropdownButtonFormField<int>);
    expect(tester.state<FormFieldState<int>>(dropdown).value, isNull);
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(series.name).last);
    await tester.pumpAndSettle();
    expect(tester.state<FormFieldState<int>>(dropdown).value, series.id);
  });

  testWidgets(
    'an unknown question type can be repaired from validation without losing its text',
    (tester) async {
      await pumpValidation(tester, const [
        ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'content/book_7.json',
          jsonPath: r'$.levels[0].questions[1].type',
          message: 'Unsupported type',
        ),
      ], question: targetQuestion.copyWith(type: 'invalid_type'));
      await tester.tap(find.byTooltip('Edit in Explorer'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Unknown question type'), findsOneWidget);
      final dropdown = find.byType(DropdownButtonFormField<String>).first;
      expect(tester.state<FormFieldState<String>>(dropdown).value, isNull);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('True / False').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Unknown question type'), findsNothing);
      expect(
        find.widgetWithText(TextFormField, targetQuestion.questionText),
        findsOneWidget,
      );
    },
  );

  testWidgets('a broken multiple-choice option can be opened from validation', (
    tester,
  ) async {
    await pumpValidation(
      tester,
      const [
        ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'content/book_7.json',
          jsonPath: r'$.levels[0].questions[1].correct_option',
          message: 'Invalid option',
        ),
      ],
      question: targetQuestion.copyWith(
        type: 'multiple_choice',
        correctOption: 'invalid',
      ),
    );
    await tester.tap(find.byTooltip('Edit in Explorer'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final dropdown = find.byType(DropdownButtonFormField<String>).last;
    expect(tester.state<FormFieldState<String>>(dropdown).value, isNull);
    expect(
      find.widgetWithText(TextFormField, targetQuestion.questionText),
      findsOneWidget,
    );
  });

  testWidgets('a unique missing cover opens its book without an indexed path', (
    tester,
  ) async {
    await pumpValidation(tester, const [
      ValidationIssue(
        severity: ValidationSeverity.warning,
        sourceFile: 'books.json',
        jsonPath: 'asset_image',
        message: 'Asset not found: assets/images/book_7/book_7.webp',
      ),
    ]);
    await tester.tap(find.byTooltip('Edit in Explorer'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Book'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, book.title), findsOneWidget);
  });

  testWidgets(
    'validation opens the referenced question, not its sibling or parent',
    (tester) async {
      await pumpValidation(tester, const [
        ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'content/book_7.json',
          jsonPath: r'$.levels[0].questions[1].explanation',
          message: 'Missing explanation',
        ),
        ValidationIssue(
          severity: ValidationSeverity.error,
          sourceFile: 'content/book_7.json',
          jsonPath: r'$.levels[0].questions[99].explanation',
          message: 'No existing question',
        ),
      ]);
      expect(find.byTooltip('Edit in Explorer'), findsOneWidget);
      await tester.tap(find.byTooltip('Edit in Explorer'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Question'), findsOneWidget);
      expect(
        find.widgetWithText(TextFormField, targetQuestion.questionText),
        findsOneWidget,
      );
    },
  );

  testWidgets('overview opens create forms without adding drafts', (
    tester,
  ) async {
    final container = await pumpExplorer(tester, surface: const Size(780, 700));
    await tester.tap(find.text('New series'));
    await tester.pumpAndSettle();
    expect(find.text('New Series'), findsOneWidget);
    await tester.tap(find.byTooltip('Show Explorer overview'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New book'));
    await tester.pumpAndSettle();
    expect(find.text('New Book'), findsOneWidget);
    expect(container.read(contentStateProvider).series, [series]);
    expect(container.read(contentStateProvider).books, [book]);
  });

  testWidgets('new book order follows the chosen series', (tester) async {
    await pumpExplorer(
      tester,
      surface: const Size(1200, 960),
      initial: state().copyWith(
        series: [
          series,
          series.copyWith(id: 2, name: 'Second series', sortOrder: 2),
        ],
      ),
    );
    await tester.tap(find.text('New book'));
    await tester.pumpAndSettle();
    final order = find.widgetWithText(TextFormField, 'Book Order');
    expect(
      find.descendant(of: order, matching: find.text('2')),
      findsOneWidget,
    );
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second series').last);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: order, matching: find.text('1')),
      findsOneWidget,
    );
  });

  testWidgets('book creation uses the latest series length when saving', (
    tester,
  ) async {
    final container = await pumpExplorer(
      tester,
      surface: const Size(1200, 960),
    );
    await tester.tap(find.text('New book'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Title *'),
      'New title',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Description *'),
      'Description',
    );
    tester
        .widget<InlineImagePicker>(find.byType(InlineImagePicker))
        .onPathChanged('assets/images/new.png');
    container
        .read(contentStateProvider.notifier)
        .addBook(
          book.copyWith(id: 8, bookOrder: 2, contentFile: 'book_8.json'),
        );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create Book'));
    await tester.pumpAndSettle();
    final saved = container
        .read(contentStateProvider)
        .books
        .singleWhere((b) => b.title == 'New title');
    expect(saved.bookOrder, 3);
  });

  testWidgets('recent edits reopen a saved series by its new name', (
    tester,
  ) async {
    await pumpExplorer(tester, surface: const Size(1100, 900));
    await tester.tap(find.text(series.name));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, series.name),
      'Renamed',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update Series'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show Explorer overview'));
    await tester.pumpAndSettle();
    expect(find.text('Recently edited'), findsOneWidget);
    final recent = find.descendant(
      of: find.byType(EditPanel),
      matching: find.textContaining('Renamed'),
    );
    await tester.tap(recent);
    await tester.pumpAndSettle();
    expect(find.text('Edit Series'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Renamed'), findsOneWidget);
  });

  testWidgets(
    'question search results leave space at the divider and can be cleared',
    (tester) async {
      await pumpExplorer(
        tester,
        surface: const Size(820, 750),
        initial: withQuestions(),
      );
      await search(tester, 'uniquely');
      final title = find.text(targetQuestion.questionText);
      final panel = tester.getRect(find.byType(TreePanel));
      expect(tester.getRect(title).right, lessThanOrEqualTo(panel.right - 8));
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        isEmpty,
      );
    },
  );

  testWidgets('a dirty narrow toolbar keeps bulk add and undo reachable', (
    tester,
  ) async {
    final container = await pumpExplorer(tester, surface: const Size(560, 800));
    await selectLevel(tester);
    final baseline = container.read(contentStateProvider);
    container.read(savedBaselineProvider.notifier).state = baseline;
    container.read(historyProvider.notifier).pushState(baseline);
    container
        .read(contentStateProvider.notifier)
        .updateSeries(series.copyWith(name: 'Changed'));
    await tester.pumpAndSettle();
    expect(container.read(isDirtyProvider), isTrue);
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Undo').hitTestable(), findsOneWidget);
    final bulk = find.byTooltip('Bulk Add Questions');
    await tester.tap(
      bulk.evaluate().isEmpty ? find.text('Bulk Add Questions') : bulk,
    );
    await tester.pumpAndSettle();
    expect(find.text('Preview'), findsOneWidget);
  });

  testWidgets('cancelling an issue shortcut keeps the current editor draft', (
    tester,
  ) async {
    await pumpValidation(tester, const [
      ValidationIssue(
        severity: ValidationSeverity.error,
        sourceFile: 'books.json',
        jsonPath: r'$[0].title',
        message: 'Missing title',
      ),
    ]);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ValidationReportScreen)),
    );
    final original = SelectedSeries(seriesId: series.id);
    container.read(explorerSelectionProvider.notifier).state = original;
    container.read(formDraftDirtyProvider.notifier).state = true;
    await tester.tap(find.byTooltip('Edit in Explorer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(container.read(formDraftDirtyProvider), isTrue);
    expect(container.read(explorerSelectionProvider), same(original));
    expect(find.text('Missing title'), findsOneWidget);
  });

  group('panel genişlikleri', () {
    testWidgets('dar pencerede JSON paneli açıkken form paneli ezilmez', (
      tester,
    ) async {
      await pumpExplorer(tester, surface: const Size(700, 700));
      await toggleJsonPreview(tester);

      final editWidth = tester.getSize(find.byType(EditPanel)).width;
      expect(editWidth, greaterThanOrEqualTo(300));
      expect(tester.takeException(), isNull);
    });

    testWidgets('çok dar pencerede bile form paneli kullanılabilir kalır', (
      tester,
    ) async {
      await pumpExplorer(tester, surface: const Size(640, 700));
      await toggleJsonPreview(tester);

      expect(tester.getSize(find.byType(EditPanel)).width, greaterThan(200));
      expect(tester.takeException(), isNull);
    });

    testWidgets('geniş pencerede tercih edilen genişlikler korunur', (
      tester,
    ) async {
      await pumpExplorer(tester, surface: const Size(1600, 800));
      await toggleJsonPreview(tester);

      expect(tester.getSize(find.byType(EditPanel)).width, greaterThan(900));
    });
  });

  group('Bulk Add dialog', () {
    testWidgets('a batch updates recents newest first and undo restores it once', (
      tester,
    ) async {
      final scope = await pumpExplorer(tester, surface: const Size(1400, 900));
      await selectLevel(tester);
      await tester.tap(find.text('Bulk Add Questions'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        ),
        [for (var i = 1; i <= 6; i++) 'Item $i\nA\nB\nC\nD\nA\n'].join('\n'),
      );
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await tester.pumpAndSettle();

      final expected = [for (var i = 6; i >= 2; i--) ('Question', i)];
      expect(scope.read(recentEditsProvider), expected);
      expect(scope.read(historyProvider).undoStack, hasLength(1));
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(scope.read(recentEditsProvider), isEmpty);
      expect(scope.read(contentStateProvider).contentFiles[book.contentFile]!.single.questions, isEmpty);
      expect(scope.read(contentStateProvider).idCounters.question, 6);
      await tester.tap(find.byTooltip('Redo'));
      await tester.pumpAndSettle();
      expect(scope.read(recentEditsProvider), expected);
    });

    testWidgets('küçük pencerede taşmaz', (tester) async {
      await pumpExplorer(tester, surface: const Size(620, 520));
      await selectLevel(tester);

      await tester.tap(find.text('Bulk Add Questions'));
      await tester.pumpAndSettle();

      expect(find.text('Preview'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('onaydan sonra kaç soru eklendiğini bildirir', (tester) async {
      final container = await pumpExplorer(
        tester,
        surface: const Size(1400, 900),
      );
      await selectLevel(tester);

      await tester.tap(find.text('Bulk Add Questions'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        ),
        'Soru bir\nŞık A\nŞık B\nŞık C\nŞık D\nA\n'
        '\n'
        'Soru iki\nŞık A\nŞık B\nŞık C\nŞık D\nB\n',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await tester.pumpAndSettle();

      expect(
        container
            .read(contentStateProvider)
            .contentFiles['book_7.json']!
            .single
            .questions
            .length,
        2,
      );
      expect(find.textContaining('2 questions added'), findsOneWidget);
    });
  });

  group('JSON preview paneli', () {
    testWidgets('create seçiminde "not found" demez', (tester) async {
      await pumpExplorer(tester, surface: const Size(1400, 900));
      await toggleJsonPreview(tester);

      await tester.tap(find.text('Add Series'));
      await tester.pumpAndSettle();

      expect(find.text('Item not found'), findsNothing);
      expect(find.textContaining('Not saved yet'), findsOneWidget);
    });

    testWidgets('uzun satırlar yatay kaydırılabilir', (tester) async {
      await pumpExplorer(tester, surface: const Size(1400, 900));
      await toggleJsonPreview(tester);
      await selectLevel(tester);

      final horizontal = find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
      );
      expect(horizontal, findsOneWidget);

      final position = tester
          .state<ScrollableState>(
            find
                .descendant(of: horizontal, matching: find.byType(Scrollable))
                .first,
          )
          .position;
      // Uzun asset yolu panelden taşıyor; taşan kısım erişilebilir olmalı.
      expect(position.maxScrollExtent, greaterThan(0));

      final before = tester.getTopLeft(find.byType(SelectableText));
      position.jumpTo(100);
      await tester.pumpAndSettle();

      expect(
        tester.getTopLeft(find.byType(SelectableText)).dx,
        lessThan(before.dx),
      );
    });
  });

  group('araç çubuğu dili', () {
    testWidgets('değişiklik günlüğü İngilizce etiketlenir', (tester) async {
      final container = await pumpExplorer(
        tester,
        surface: const Size(1400, 900),
      );
      // Dirty göstergesi ancak kaydedilmiş bir baseline varken çıkar.
      container.read(savedBaselineProvider.notifier).state = container.read(
        contentStateProvider,
      );
      await selectLevel(tester);

      // Bir düzenleme yap ki dirty göstergesi ve buton görünsün.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Title *'),
        'Yeni bölüm',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Update Level'));
      await tester.pumpAndSettle();

      expect(find.text('Değişiklikler'), findsNothing);
      expect(find.text('Changes'), findsOneWidget);

      await tester.tap(find.text('Changes'));
      await tester.pumpAndSettle();

      expect(find.text('Kapat'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Close'), findsOneWidget);
    });
  });
}
