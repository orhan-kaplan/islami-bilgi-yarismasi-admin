import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/feedback_models.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/feedback_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/save_failure_providers.dart';

import '../../helpers/fake_asset_server.dart';
import '../../helpers/file_versions.dart';

/// The mobile app shows a feedback title and message as they are, so a card
/// that was added but never filled must not reach `feedback.json`.
const _path = 'data/feedback.json';
const _blank = FeedbackMessageModel(title: '', message: '', emoji: '📝');
const _filled = FeedbackMessageModel(title: 't', message: 'm', emoji: '📝');

String _shipped() =>
    File('../islami-bilgi-yarismasi/assets/data/feedback.json')
        .readAsStringSync();

FeedbackContentState _shippedState() => FeedbackContentState.fromJson(
    jsonDecode(_shipped()) as Map<String, dynamic>);

void main() {
  group('validateFeedbackSchema', () {
    test('accepts the shipped feedback.json', () {
      expect(validateFeedbackSchema(_shippedState()), isEmpty);
    });

    test('rejects a blank title or message and names its position', () {
      final state = _shippedState();
      final perfect = state.quiz['perfect']!;
      final comeback = state.comeback;

      final errors = validateFeedbackSchema(state.copyWith(
        quiz: {
          ...state.quiz,
          'perfect': [...perfect, _filled.copyWith(title: '  ')],
        },
        comeback: [_filled.copyWith(message: '\n'), ...comeback],
      ));

      expect(errors, [
        'quiz.perfect, message ${perfect.length + 1}: '
            'title and message must not be empty',
        'comeback, message 1: title and message must not be empty',
      ]);
    });

    test('rejects a blank player title and names its position', () {
      final state = _shippedState();

      final errors = validateFeedbackSchema(state.copyWith(titles: [
        ...state.titles,
        const PlayerTitleModel(
            title: ' ', icon: '🌟', requiredBooks: 99, profileImage: ''),
      ]));

      expect(errors,
          ['titles, title ${state.titles.length + 1}: title must not be empty']);
    });
  });

  group('auto-save with a blank message', () {
    late FakeAssetServer server;
    late ProviderContainer container;

    FeedbackContentNotifier content() =>
        container.read(feedbackContentProvider.notifier);
    int blankIndex() => content().state.comeback.length - 1;

    /// An edit of another card, then an added card that is not filled yet.
    Future<void> addBlank(WidgetTester tester) async {
      server = FakeAssetServer()..seed(_path, _shipped());
      container = ProviderContainer(overrides: [
        replaceableFiles,
        assetServerClientProvider
            .overrideWithValue(AssetServerClient(client: server.client)),
        isServerConnectedProvider.overrideWithValue(true),
      ]);
      addTearDown(container.dispose);
      content().importContent(_shippedState());
      container.read(feedbackLoadProvider.notifier).markLoaded();
      container.listen(feedbackAutoSaveProvider, (_, _) {});

      content().updateMessage('comeback', null, 0, _filled);
      content().addMessage('comeback', null, _blank);
      await tester.pump(const Duration(seconds: 3));

      expect(server.writes[_path], isNull);
      expect(container.read(feedbackAutoSaveProvider),
          FeedbackSaveStatus.error);
      expect(
          container.read(saveFailuresProvider)[_path]?.message,
          'comeback, message ${blankIndex() + 1}: '
          'title and message must not be empty');
    }

    Future<List<dynamic>> expectRecovered(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 3));
      expect(container.read(feedbackAutoSaveProvider),
          FeedbackSaveStatus.saved);
      expect(container.read(saveFailuresProvider), isEmpty);
      final comeback = server.json(_path)['comeback'] as List;
      expect((comeback.first as Map)['title'], 't',
          reason: 'the edit made before the blank card was lost');
      await tester.pump(const Duration(seconds: 3)); // status reset timer
      container.dispose(); // stops the connectivity poll
      return comeback;
    }

    testWidgets('gives the reason and saves once the card is filled',
        (tester) async {
      await addBlank(tester);

      content().updateMessage(
          'comeback', null, blankIndex(), _filled.copyWith(title: 'new'));

      final comeback = await expectRecovered(tester);
      expect((comeback.last as Map)['title'], 'new');
    });

    testWidgets('saves once the card is removed', (tester) async {
      await addBlank(tester);
      final count = blankIndex();

      content().removeMessage('comeback', null, count);

      expect(await expectRecovered(tester), hasLength(count));
    });
  });
}
