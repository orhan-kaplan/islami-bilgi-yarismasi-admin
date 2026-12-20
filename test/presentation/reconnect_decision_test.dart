@TestOn('chrome')
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:islami_bilgi_yarismasi_admin/data/models/feedback_models.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/hadith_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/feedback_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/main.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/save_failure_providers.dart';

import '../helpers/fake_asset_server.dart';

class _Connection extends StateNotifier<ServerConnectivity>
    implements ServerConnectivityNotifier {
  _Connection() : super(ServerConnectivity.connected);
  void disconnect() => state = ServerConnectivity.disconnected;
  void reconnect() => state = ServerConnectivity.connected;
}

String _feedback([String title = 'Remote']) {
  final messages = [
    {'title': title, 'message': 'Message', 'emoji': 'A'},
  ];
  return jsonEncode({
    for (final entry in kRequiredFeedbackSubcategories.entries)
      entry.key: {for (final key in entry.value) key: messages},
    'comeback': messages,
    'streak': {'3': messages},
    'titles': [
      {
        'title': 'Title',
        'icon': 'T',
        'required_books': 0,
        'profile_image': 'images/profile.webp',
      },
    ],
  });
}

void main() {
  const hadiths = 'data/hadiths.json';
  const config = 'data/game_config.json';
  const feedback = 'data/feedback.json';

  Future<(FakeAssetServer, _Connection, ProviderContainer)> openTab(
    WidgetTester tester,
  ) async {
    final server = FakeAssetServer()
      ..seed('data/series.json', '[]')
      ..seed('data/books.json', '[]')
      ..seed('data/rewards.json', '[]')
      ..seed('data/id_counters.json', '{}')
      ..seed(hadiths, '[]')
      ..seed(config, '{"quiz":{"lives":5}}')
      ..seed(feedback, _feedback());
    final connection = _Connection();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          assetServerClientProvider.overrideWithValue(
            AssetServerClient(client: server.client),
          ),
          serverConnectivityProvider.overrideWith((ref) => connection),
        ],
        child: const AdminApp(),
      ),
    );
    await tester.pumpAndSettle();
    final tab = ProviderScope.containerOf(
      tester.element(find.byType(AdminApp)),
      listen: false,
    );
    expect(tab.read(feedbackLoadProvider), FeedbackLoadStatus.loaded);
    expect(tab.read(gameConfigLoadProvider), GameConfigLoadStatus.loaded);
    expect(tab.read(feedbackContentProvider).comeback.single.title, 'Remote');
    expect(tab.read(gameConfigProvider).quiz.lives, 5);
    expect(tab.read(hasUnsavedWorkProvider), isFalse);
    return (server, connection, tab);
  }

  void editSidecars(
    ProviderContainer tab, {
    String title = 'Local',
    int lives = 6,
  }) {
    tab
        .read(feedbackContentProvider.notifier)
        .updateMessage(
          'comeback',
          null,
          0,
          FeedbackMessageModel(title: title, message: 'Message', emoji: 'B'),
        );
    final game = tab.read(gameConfigProvider);
    tab
        .read(gameConfigProvider.notifier)
        .importContent(game.copyWith(quiz: game.quiz.copyWith(lives: lives)));
  }

  Future<void> save(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Ctrl+S skips loaded feedback and config when only quiz content changed',
    (tester) async {
      final (server, _, tab) = await openTab(tester);
      tab
          .read(contentStateProvider.notifier)
          .addHadith(const HadithModel(text: 'Local', source: 'Test'));
      await save(tester);
      expect(jsonDecode(server.files[hadiths]!).single['text'], 'Local');
      expect(server.log, isNot(contains('PUT $feedback')));
      expect(server.log, isNot(contains('PUT $config')));
      expect(tab.read(hasUnsavedWorkProvider), isFalse);
      await finish(tester);
    },
  );

  testWidgets(
    'conflicting feedback and config edits report 412 and keep both versions',
    (tester) async {
      final (server, _, tab) = await openTab(tester);
      editSidecars(tab);
      server.seed(feedback, _feedback('Another tab'));
      server.seed(config, '{"quiz":{"lives":7}}');
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      final failures = tab.read(saveFailuresProvider);
      expect(
        [failures[feedback]?.statusCode, failures[config]?.statusCode],
        [412, 412],
      );
      expect(server.json(feedback)['comeback'].single['title'], 'Another tab');
      expect(server.json(config)['quiz']['lives'], 7);
      expect(tab.read(feedbackContentProvider).comeback.single.title, 'Local');
      expect(tab.read(gameConfigProvider).quiz.lives, 6);
      expect(tab.read(hasUnsavedWorkProvider), isTrue);
      await finish(tester);
    },
  );

  testWidgets(
    'Dismiss keeps later edits paused until Ctrl+S saves the latest versions',
    (tester) async {
      final (server, connection, tab) = await openTab(tester);
      connection.disconnect();
      await tester.pump();
      tab
          .read(contentStateProvider.notifier)
          .addHadith(const HadithModel(text: 'Local', source: 'Test'));
      editSidecars(tab);
      await tester.pump(const Duration(milliseconds: 100));
      connection.reconnect();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dismiss'));
      await tester.pumpAndSettle();
      expect(find.text('Server Reconnected'), findsNothing);
      tab
          .read(contentStateProvider.notifier)
          .updateHadith(0, const HadithModel(text: 'Latest', source: 'Test'));
      editSidecars(tab, title: 'Latest', lives: 7);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(server.writes.keys, isEmpty);
      expect(tab.read(hasUnsavedWorkProvider), isTrue);
      await save(tester);
      expect(jsonDecode(server.files[hadiths]!).single['text'], 'Latest');
      expect(server.json(feedback)['comeback'].single['title'], 'Latest');
      expect(server.json(config)['quiz']['lives'], 7);
      expect(tab.read(hasUnsavedWorkProvider), isFalse);
      await finish(tester);
    },
  );

  Future<void> reloadOfflineDrafts(
    WidgetTester tester,
    _Connection connection,
    ProviderContainer tab,
  ) async {
    connection.disconnect();
    await tester.pump();
    tab
        .read(contentStateProvider.notifier)
        .addHadith(const HadithModel(text: 'Offline', source: 'Test'));
    editSidecars(tab);
    await tester.pump(const Duration(milliseconds: 100));
    connection.reconnect();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reload from Server'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'edits during a slow feedback reload auto-save after all files have loaded',
    (tester) async {
      final (server, connection, tab) = await openTab(tester);
      final release = Completer<void>();
      server.intercept = (request) async {
        if (request.method == 'GET' && request.url.path.endsWith(feedback)) {
          await release.future;
        }
        return null;
      };
      await reloadOfflineDrafts(tester, connection, tab);
      expect(tab.read(autoLoadProvider), AutoLoadStatus.loaded);
      expect(tab.read(contentStateProvider).hadiths, isEmpty);
      expect(tab.read(gameConfigLoadProvider), GameConfigLoadStatus.loaded);
      expect(tab.read(gameConfigProvider).quiz.lives, 5);
      expect(tab.read(feedbackLoadProvider), FeedbackLoadStatus.loading);

      tab
          .read(contentStateProvider.notifier)
          .addHadith(const HadithModel(text: 'New', source: 'Test'));
      final game = tab.read(gameConfigProvider);
      tab
          .read(gameConfigProvider.notifier)
          .importContent(game.copyWith(quiz: game.quiz.copyWith(lives: 7)));
      await tester.pump(const Duration(seconds: 3));
      expect(server.writes.keys, isEmpty);
      expect(tab.read(hasUnsavedWorkProvider), isTrue);

      release.complete();
      await tester.pumpAndSettle();
      expect(tab.read(feedbackLoadProvider), FeedbackLoadStatus.loaded);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(server.writes.keys, unorderedEquals([hadiths, config]));
      expect(jsonDecode(server.files[hadiths]!).single['text'], 'New');
      expect(server.json(config)['quiz']['lives'], 7);
      expect(tab.read(hasUnsavedWorkProvider), isFalse);
      await finish(tester);
    },
  );

  testWidgets(
    'Ctrl+S reports a save error and keeps the draft after feedback reload fails',
    (tester) async {
      final (server, connection, tab) = await openTab(tester);
      server.intercept = (request) async =>
          request.method == 'GET' && request.url.path.endsWith(feedback)
          ? http.Response('{"error":"unavailable"}', 500)
          : null;
      await reloadOfflineDrafts(tester, connection, tab);
      expect(tab.read(feedbackLoadProvider), FeedbackLoadStatus.failed);
      await save(tester);
      expect(tab.read(hasSaveErrorProvider), isTrue);
      expect(
        tab.read(feedbackAutoSaveProvider.notifier).hasPendingChange,
        isTrue,
      );
      expect(tab.read(feedbackContentProvider).comeback.single.title, 'Local');
      expect(server.json(feedback)['comeback'].single['title'], 'Remote');
      expect(server.writes.keys, isEmpty);
      await finish(tester);
    },
  );

  for (final decision in ['Save to Server', 'Reload from Server']) {
    testWidgets(
      'offline edits wait for the reconnect decision and follow $decision',
      (tester) async {
        final (server, connection, tab) = await openTab(tester);
        connection.disconnect();
        await tester.pump();
        tab
            .read(contentStateProvider.notifier)
            .addHadith(const HadithModel(text: 'Local', source: 'Test'));
        editSidecars(tab);
        await tester.pump(const Duration(milliseconds: 100));
        connection.reconnect();
        await tester.pumpAndSettle();
        expect(find.text('Server Reconnected'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(
          server.writes.keys,
          isEmpty,
          reason: 'No decision has been made',
        );
        expect(tab.read(hasUnsavedWorkProvider), isTrue);

        await tester.tap(find.text(decision));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text('Server Reconnected'), findsNothing);
        if (decision == 'Save to Server') {
          expect(jsonDecode(server.files[hadiths]!).single['text'], 'Local');
          expect(server.json(feedback)['comeback'].single['title'], 'Local');
          expect(server.json(config)['quiz']['lives'], 6);
        } else {
          expect(server.writes.keys, isEmpty);
          expect(tab.read(contentStateProvider).hadiths, isEmpty);
          expect(
            tab.read(feedbackContentProvider).comeback.single.title,
            'Remote',
          );
          expect(tab.read(gameConfigProvider).quiz.lives, 5);
        }
        expect(tab.read(hasUnsavedWorkProvider), isFalse);
        await finish(tester);
      },
    );
  }
}
