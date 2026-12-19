import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/validation_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/inline_image_picker.dart';

import '../../helpers/fake_asset_server.dart';

// Review follow-up 3 (A7 regression): the missing-asset check lists folders
// through a cached provider. An upload made by a form's image picker (not by
// an asset tab) must not leave a false "Asset not found" for the new path, and
// a folder whose listing failed must be retried by the next run.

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

BookModel _book(String image) => BookModel(
      id: 1,
      title: 'B',
      description: 'd',
      assetImage: image,
      bookOrder: 1,
      seriesId: 1,
      contentFile: 'book_1.json',
    );

ContentState _state(String image) => ContentState(
      series: const [],
      books: [_book(image)],
      contentFiles: const {'book_1.json': []},
      rewards: const [],
      hadiths: const [],
    );

List<String> _messages(List issues) =>
    [for (final i in issues) i.message as String];

void main() {
  ProviderContainer makeContainer(FakeAssetServer server, String image) {
    final c = ProviderContainer(overrides: [
      assetServerClientProvider
          .overrideWithValue(AssetServerClient(client: server.client)),
      isServerConnectedProvider.overrideWithValue(true),
      contentStateProvider
          .overrideWith((ref) => ContentNotifier(_state(image))),
    ]);
    addTearDown(c.dispose);
    c.listen(missingAssetValidationProvider, (_, _) {});
    return c;
  }

  testWidgets('uploading through InlineImagePicker leaves no false '
      '"Asset not found" for the new path', (tester) async {
    final server = FakeAssetServer()..seed('images/book_1/old.webp', 'x');
    final container = makeContainer(server, 'assets/images/book_1/old.webp');
    FilePicker.platform = _FakePicker(FilePickerResult([
      PlatformFile(
        name: 'cover.png',
        size: 3,
        bytes: Uint8List.fromList([1, 2, 3]),
      ),
    ]));

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: InlineImagePicker(
            currentAppPath: null,
            defaultDirectory: 'images/book_1/',
            targetFileName: 'book_1',
            onPathChanged: (path) => container
                .read(contentStateProvider.notifier)
                .updateBook(_book(path)),
          ),
        ),
      ),
    ));

    // Prime the listing cache with the folder as it is before the upload.
    final primed = await tester.runAsync(
        () => container.read(missingAssetValidationProvider.future));
    expect(primed, isEmpty);

    await tester.tap(find.byType(InkWell).first);
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(
        const Duration(milliseconds: 100)));
    await tester.pump();

    expect(server.files, contains('images/book_1/book_1.webp'),
        reason: 'precondition: the upload reached the server');
    expect(container.read(contentStateProvider).books.single.assetImage,
        'assets/images/book_1/book_1.webp');

    final issues = await tester.runAsync(
        () => container.read(missingAssetValidationProvider.future));
    expect(_messages(issues!), isNot(contains(contains('book_1.webp'))),
        reason: 'the file was just uploaded, it exists');
  });

  test('a folder whose listing failed is retried by the next validation run',
      () async {
    final server = FakeAssetServer();
    var failListing = true;
    server.intercept = (r) async {
      if (failListing && r.url.path == '/api/list/images/book_1') {
        return http.Response('{"error":"boom"}', 500);
      }
      return null;
    };
    final container = makeContainer(server, 'assets/images/book_1/a.webp');

    expect(await container.read(missingAssetValidationProvider.future),
        isEmpty,
        reason: 'unchecked folder: no verdict yet');

    failListing = false; // the server recovers; the folder is really empty
    container.read(contentStateProvider.notifier).updateBook(
        _book('assets/images/book_1/b.webp')); // a new validation run
    await pumpEventQueue();

    final issues =
        await container.read(missingAssetValidationProvider.future);
    expect(_messages(issues), contains(contains('book_1/b.webp')),
        reason: 'the folder was listed successfully this time; b.webp is '
            'missing, so a failed listing must not stay cached as unchecked');
  });
}
