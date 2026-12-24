import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/reward_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/inline_image_picker.dart';

import '../../../helpers/fake_asset_server.dart';

class _FakePicker extends FilePicker {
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
      FilePickerResult([
        PlatformFile(
          name: 'p.png',
          size: 3,
          bytes: Uint8List.fromList('new'.codeUnits),
        ),
      ]);
}

/// A standard upload name follows the form's book choice or record id, so it
/// can name a file that another record already shows (a reward moved to
/// another book keeps its old file name).
void main() {
  const api = 'images/rewards/book_7_reward.webp';
  const appPath = 'assets/$api';

  Future<(FakeAssetServer, String)> upload(
    WidgetTester tester, {
    List<BookModel> books = const [],
    List<LevelModel> levels = const [],
    List<RewardModel> rewards = const [],
  }) async {
    final server = FakeAssetServer()..seed(api, 'old');
    FilePicker.platform = _FakePicker();
    String? picked;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        assetServerClientProvider
            .overrideWithValue(AssetServerClient(client: server.client)),
        isServerConnectedProvider.overrideWithValue(true),
        contentStateProvider.overrideWith((ref) => ContentNotifier(ContentState(
              series: const [],
              books: books,
              contentFiles: {'book_1.json': levels},
              rewards: rewards,
              hadiths: const [],
            ))),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: InlineImagePicker(
            currentAppPath: null,
            defaultDirectory: 'images/rewards/',
            targetFileName: 'book_7_reward',
            onPathChanged: (path) => picked = path,
          ),
        ),
      ),
    ));

    await tester.tap(find.byType(InkWell));
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    return (server, picked!);
  }

  void expectOwnFile(FakeAssetServer server, String picked) {
    expect(server.files[api], 'old', reason: 'the other record lost its image');
    expect(picked,
        matches(r'^assets/images/rewards/book_7_reward_\d+\.webp$'));
    expect(server.files[picked.substring('assets/'.length)], 'new');
  }

  testWidgets('keeps the image another reward uses', (tester) async {
    final (server, picked) = await upload(tester, rewards: const [
      RewardModel(
          title: 'Eight',
          description: 'd',
          assetImage: appPath,
          unlockBookId: 8),
    ]);
    expectOwnFile(server, picked);
  });

  testWidgets('keeps the image a book uses', (tester) async {
    final (server, picked) = await upload(tester, books: const [
      BookModel(
        id: 1,
        title: 'Book',
        description: 'd',
        assetImage: appPath,
        bookOrder: 1,
        seriesId: 1,
        contentFile: 'book_1.json',
      ),
    ]);
    expectOwnFile(server, picked);
  });

  testWidgets('keeps the image a level uses', (tester) async {
    final (server, picked) = await upload(tester, levels: const [
      LevelModel(
        id: 1,
        bookId: 1,
        categoryName: 'c',
        levelOrder: 1,
        title: 'Level',
        unlockScore: 0,
        assetImage: appPath,
        questions: [],
      ),
    ]);
    expectOwnFile(server, picked);
  });

  testWidgets('overwrites a standard name that no record uses',
      (tester) async {
    final (server, picked) = await upload(tester);
    expect(picked, appPath);
    expect(server.files[api], 'new');
    expect(server.files, hasLength(1));
  });
}
