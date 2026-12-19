import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/id_counters.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/level_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/series_form.dart';

// Review nit 5c: the id a create form shows (and builds upload file names
// from, e.g. level_<id>.webp) must be the id it saves.

void main() {
  ContentState base() => const ContentState(
        series: [
          SeriesModel(
            id: 1,
            name: 'S1',
            sortOrder: 1,
            isLocked: false,
            iconEmoji: 'x',
          ),
        ],
        books: [
          BookModel(
            id: 1,
            title: 'B1',
            description: 'd',
            assetImage: 'assets/images/book_1/c.webp',
            bookOrder: 1,
            seriesId: 1,
            contentFile: 'book_1.json',
          ),
        ],
        contentFiles: {'book_1.json': []},
        rewards: [],
        hadiths: [],
      );

  Future<ProviderContainer> pump(WidgetTester tester, Widget form) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        isServerConnectedProvider.overrideWithValue(false),
        contentStateProvider.overrideWith((ref) => ContentNotifier(base())),
      ],
      child: MaterialApp(home: Scaffold(body: form)),
    ));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  String displayedId(WidgetTester tester) => tester
      .widget<TextField>(find.descendant(
        of: find.widgetWithText(TextFormField, 'ID'),
        matching: find.byType(TextField),
      ))
      .controller!
      .text;

  testWidgets('series: the displayed id is the saved id after counters rose',
      (tester) async {
    final container = await pump(tester, const SeriesForm());
    container
        .read(contentStateProvider.notifier)
        .mergeIdCounters(const IdCounters(series: 6));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextFormField, 'Name *'), 'Fresh');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Icon Emoji *'), 'x');
    final shown = displayedId(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Create Series'));
    await tester.pumpAndSettle();

    final saved = container
        .read(contentStateProvider)
        .series
        .singleWhere((s) => s.name == 'Fresh');
    expect(saved.id.toString(), shown,
        reason: 'the form showed id $shown but saved ${saved.id}');
  });

  testWidgets('level: the displayed id is the saved id after counters rose',
      (tester) async {
    final container = await pump(
      tester,
      const LevelForm(contentFile: 'book_1.json', bookId: 1),
    );
    container
        .read(contentStateProvider.notifier)
        .mergeIdCounters(const IdCounters(level: 8));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextFormField, 'Category Name *'), 'Cat');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Title *'), 'Fresh');
    final shown = displayedId(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Create Level'));
    await tester.pumpAndSettle();

    final saved = container
        .read(contentStateProvider)
        .contentFiles['book_1.json']!
        .singleWhere((l) => l.title == 'Fresh');
    expect(saved.id.toString(), shown,
        reason: 'the form showed id $shown but saved ${saved.id}');
  });
}
