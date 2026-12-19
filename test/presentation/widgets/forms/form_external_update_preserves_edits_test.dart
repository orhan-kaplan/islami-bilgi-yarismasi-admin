import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/book_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/level_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/series_form.dart';

// A3: when the parent hands the form a new model instance (reorder, bulk add,
// another field changed elsewhere) only fields whose model value changed may
// be overwritten. A field the model left alone keeps the user's unsaved edit.

void main() {
  const level = LevelModel(
    id: 1,
    bookId: 1,
    categoryName: 'Cat',
    levelOrder: 1,
    title: 'Original title',
    unlockScore: 0,
    questions: [],
  );
  const series = SeriesModel(
    id: 1,
    name: 'Original name',
    sortOrder: 1,
    isLocked: false,
    iconEmoji: 'x',
  );
  const book = BookModel(
    id: 1,
    title: 'Original book',
    description: 'Original description',
    assetImage: 'assets/images/book_1/c.webp',
    bookOrder: 1,
    seriesId: 1,
    contentFile: 'book_1.json',
  );

  late ValueNotifier<Widget> form;

  Future<ProviderContainer> pump(WidgetTester tester, Widget initial) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    form = ValueNotifier(initial);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        isServerConnectedProvider.overrideWithValue(false),
        contentStateProvider.overrideWith((ref) => ContentNotifier(
              const ContentState(
                series: [series],
                books: [book],
                contentFiles: {
                  'book_1.json': [level]
                },
                rewards: [],
                hadiths: [],
              ),
            )),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<Widget>(
            valueListenable: form,
            builder: (_, w, _) => w,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  testWidgets('level: new instance with a changed order keeps an unsaved title',
      (tester) async {
    final container = await pump(
      tester,
      const LevelForm(contentFile: 'book_1.json', level: level),
    );
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Original title'), 'My edit');
    await tester.pump();

    form.value = LevelForm(
      contentFile: 'book_1.json',
      level: level.copyWith(levelOrder: 2),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, 'My edit'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Original title'), findsNothing);
    expect(container.read(formDraftDirtyProvider), isTrue);
  });

  testWidgets('level: a field the model did change is still refreshed',
      (tester) async {
    await pump(
      tester,
      const LevelForm(contentFile: 'book_1.json', level: level),
    );

    form.value = LevelForm(
      contentFile: 'book_1.json',
      level: level.copyWith(title: 'Renamed elsewhere'),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, 'Renamed elsewhere'),
        findsOneWidget);
  });

  testWidgets('series: new instance with a changed order keeps an unsaved name',
      (tester) async {
    final container = await pump(tester, const SeriesForm(series: series));
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Original name'), 'My edit');
    await tester.pump();

    form.value = SeriesForm(series: series.copyWith(sortOrder: 2));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, 'My edit'), findsOneWidget);
    expect(container.read(formDraftDirtyProvider), isTrue);
  });

  testWidgets('book: new instance with a changed order keeps an unsaved title',
      (tester) async {
    final container = await pump(tester, const BookForm(book: book));
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Original book'), 'My edit');
    await tester.pump();

    form.value = BookForm(book: book.copyWith(bookOrder: 2));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextFormField, 'My edit'), findsOneWidget);
    expect(container.read(formDraftDirtyProvider), isTrue);
  });
}
