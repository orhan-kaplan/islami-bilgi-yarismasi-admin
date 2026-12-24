import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/book_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/inline_image_picker.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/level_form.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/series_form.dart';

import '../../../helpers/fake_asset_server.dart';

// Re-review item 1: submitting a create form twice (double click, Enter then
// click) must create one record. While connected the id is reserved on the
// server first; no unreserved id may be committed.

const _countersPath = 'data/id_counters.json';

class _FakePicker extends FilePicker {
  _FakePicker(this.result);
  final FilePickerResult? result;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      result;
}

void main() {
  late FakeAssetServer server;
  Completer<void>? gate;

  setUp(() {
    gate = null;
    server = FakeAssetServer()
      ..seed(
        _countersPath,
        jsonEncode({
          'last_series_id': 5,
          'last_book_id': 6,
          'last_level_id': 8,
          'last_question_id': 100,
        }),
      );
    server.intercept = (r) async {
      if (gate != null && r.url.path == '/api/files/$_countersPath') {
        await gate!.future;
      }
      return null;
    };
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget form, {
    required bool connected,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        assetServerClientProvider
            .overrideWithValue(AssetServerClient(client: server.client)),
        isServerConnectedProvider.overrideWithValue(connected),
        contentStateProvider.overrideWith((ref) => ContentNotifier(
              const ContentState(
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
              ),
            )),
      ],
      child: MaterialApp(home: Scaffold(body: form)),
    ));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  /// Presses the button twice before anything can complete.
  Future<void> doubleSubmit(WidgetTester tester, String label) async {
    final onPressed =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, label))
            .onPressed!;
    onPressed();
    onPressed();
    await tester.pump();
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  group('connected, reservation still pending', () {
    testWidgets('series: two submits create one series with a reserved id',
        (tester) async {
      final container =
          await pump(tester, const SeriesForm(), connected: true);
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), 'Fresh');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Icon Emoji *'), 'x');

      gate = Completer<void>();
      await doubleSubmit(tester, 'Create Series');
      gate!.complete();
      await tester.pumpAndSettle();

      final created = container
          .read(contentStateProvider)
          .series
          .where((s) => s.name == 'Fresh')
          .toList();
      expect(created, hasLength(1), reason: 'double submit made a duplicate');
      expect(created.single.id,
          lessThanOrEqualTo(server.json(_countersPath)['last_series_id'] as int),
          reason: 'the id was committed without being reserved');
      await teardown(tester);
    });

    testWidgets('level: two submits create one level with a reserved id',
        (tester) async {
      final container = await pump(
        tester,
        const LevelForm(contentFile: 'book_1.json', bookId: 1),
        connected: true,
      );
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Category Name *'), 'Cat');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Title *'), 'Fresh');

      gate = Completer<void>();
      await doubleSubmit(tester, 'Create Level');
      gate!.complete();
      await tester.pumpAndSettle();

      final created = container
          .read(contentStateProvider)
          .contentFiles['book_1.json']!
          .where((l) => l.title == 'Fresh')
          .toList();
      expect(created, hasLength(1), reason: 'double submit made a duplicate');
      expect(created.single.id,
          lessThanOrEqualTo(server.json(_countersPath)['last_level_id'] as int),
          reason: 'the id was committed without being reserved');
      await teardown(tester);
    });

    testWidgets('book: two submits create one book with a reserved id',
        (tester) async {
      FilePicker.platform = _FakePicker(FilePickerResult([
        PlatformFile(
          name: 'cover.png',
          size: 3,
          bytes: Uint8List.fromList([1, 2, 3]),
        ),
      ]));
      final container = await pump(
        tester,
        const BookForm(seriesId: 1),
        connected: true,
      );
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Title *'), 'Fresh');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Description *'), 'Desc');
      // The cover upload reserves the id (its folder and file are named
      // after it).
      await tester.tap(find.descendant(
          of: find.byType(InlineImagePicker), matching: find.byType(InkWell)));
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pump();

      await doubleSubmit(tester, 'Create Book');
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();

      final created = container
          .read(contentStateProvider)
          .books
          .where((b) => b.title == 'Fresh')
          .toList();
      expect(created, hasLength(1), reason: 'double submit made a duplicate');
      expect(created.single.id,
          lessThanOrEqualTo(server.json(_countersPath)['last_book_id'] as int),
          reason: 'the id was committed without being reserved');
      await teardown(tester);
    });

    testWidgets('book: says when its folder did not reach pubspec.yaml',
        (tester) async {
      FilePicker.platform = _FakePicker(FilePickerResult([
        PlatformFile(
          name: 'cover.png',
          size: 3,
          bytes: Uint8List.fromList([1, 2, 3]),
        ),
      ]));
      server.intercept = (r) async => switch (r.url.path) {
            '/api/sync-pubspec' => http.Response('{"error":"no anchor"}', 409),
            final path when path.startsWith('/api/folders/') =>
              http.Response('{"success":true}', 201),
            _ => null,
          };
      await pump(tester, const BookForm(seriesId: 1), connected: true);
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Title *'), 'Fresh');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Description *'), 'Desc');
      await tester.tap(find.descendant(
          of: find.byType(InlineImagePicker), matching: find.byType(InkWell)));
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pump();
      ScaffoldMessenger.of(tester.element(find.byType(BookForm)))
          .clearSnackBars();
      await tester.tap(find.widgetWithText(FilledButton, 'Create Book'));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();
      expect(
          find.textContaining('Book created, but pubspec.yaml'), findsOneWidget);
      expect(find.textContaining('no anchor'), findsOneWidget);
      await teardown(tester);
    });
  });

  group('offline', () {
    testWidgets('series: a double click creates one series', (tester) async {
      final container =
          await pump(tester, const SeriesForm(), connected: false);
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name *'), 'Fresh');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Icon Emoji *'), 'x');

      await doubleSubmit(tester, 'Create Series');
      await tester.pumpAndSettle();

      expect(
          container
              .read(contentStateProvider)
              .series
              .where((s) => s.name == 'Fresh'),
          hasLength(1));
      await teardown(tester);
    });

    testWidgets('level: a double click creates one level', (tester) async {
      final container = await pump(
        tester,
        const LevelForm(contentFile: 'book_1.json', bookId: 1),
        connected: false,
      );
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Category Name *'), 'Cat');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Title *'), 'Fresh');

      await doubleSubmit(tester, 'Create Level');
      await tester.pumpAndSettle();

      expect(
          container
              .read(contentStateProvider)
              .contentFiles['book_1.json']!
              .where((l) => l.title == 'Fresh'),
          hasLength(1));
      await teardown(tester);
    });
  });
}
