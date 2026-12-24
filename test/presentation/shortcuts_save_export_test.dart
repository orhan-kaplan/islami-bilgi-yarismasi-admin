// AppShortcuts listens to browser keydown through dart:js_interop, so this
// runs with `flutter test --platform chrome`.
@TestOn('chrome')
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/feedback_models.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/hadith_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/router/app_router.dart';

import '../helpers/file_versions.dart';

// A5: the ZIP only carries feedback.json / game_config.json when they were
// loaded; an unloaded (empty) feedback state used to block every offline export.
// A9: Ctrl/Cmd+E downloads a ZIP; while connected that must not move the
// "saved" baseline (the files on the server did not change).
// A18: Ctrl/Cmd+S must only mark the session as synced once the writes
// actually succeeded.

ContentState _state(List<HadithModel> hadiths) => ContentState(
      series: const [
        SeriesModel(
          id: 1,
          name: 'Seri',
          sortOrder: 1,
          isLocked: false,
          iconEmoji: 'A',
        ),
      ],
      books: const [
        BookModel(
          id: 1,
          title: 'Kitap',
          description: 'Açıklama',
          assetImage: 'assets/images/book_1/cover.webp',
          bookOrder: 1,
          seriesId: 1,
          contentFile: 'book_1.json',
        ),
      ],
      contentFiles: const {'book_1.json': []},
      rewards: const [],
      hadiths: hadiths,
    );

FeedbackContentState _validFeedback() {
  FeedbackMessageModel msg(String title) => FeedbackMessageModel(
        title: title,
        message: 'Test message',
        emoji: '🎉',
        shouldRepeat: true,
      );

  return FeedbackContentState(
    quiz: {
      'speed_demon': [msg('Speed')],
      'perfect': [msg('Perfect')],
      'one_wrong': [msg('One Wrong')],
      'two_wrong': [msg('Two Wrong')],
      'good': [msg('Good')],
      'moderate': [msg('Moderate')],
      'failure': [msg('Failure')],
    },
    speedQuiz: {
      'combo_master': [msg('Combo')],
      'high_score': [msg('High')],
      'time_expired': [msg('Expired')],
      'moderate': [msg('Moderate')],
      'low': [msg('Low')],
    },
    time: {
      'seher': [msg('Seher')],
      'morning': [msg('Morning')],
      'noon': [msg('Noon')],
      'afternoon': [msg('Afternoon')],
      'evening': [msg('Evening')],
      'night': [msg('Night')],
      'teheccud': [msg('Teheccud')],
    },
    comeback: [msg('Comeback')],
    streak: {
      '3': [msg('3 days')],
      '7': [msg('7 days')],
      '30': [msg('30 days')],
    },
    titles: const [
      PlayerTitleModel(
        title: 'İlim Yolcusu',
        icon: '🌱',
        requiredBooks: 0,
        profileImage: 'images/seed/profile_icon_seed.webp',
      ),
    ],
    learned: {
      '100': [msg('100%')],
      '75': [msg('75%')],
      '50': [msg('50%')],
      '25': [msg('25%')],
      '0': [msg('0%')],
    },
  );
}

void main() {
  const hadith = HadithModel(text: 'Hadis', source: 'Kaynak');

  Future<ProviderContainer> pumpApp(
    WidgetTester tester, {
    required int putStatus,
    bool validSidecars = true,
  }) async {
    late ProviderContainer container;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        replaceableFiles,
        assetServerClientProvider.overrideWithValue(AssetServerClient(
          client: MockClient((r) async {
            if (r.method == 'PUT') {
              if (putStatus >= 400) {
                return http.Response(
                    '{"error":"Target is read-only"}', putStatus);
              }
              return http.Response('{"success":true}', putStatus);
            }
            return http.Response('down', 500);
          }),
        )),
        isServerConnectedProvider.overrideWithValue(true),
        if (validSidecars)
          feedbackContentProvider
              .overrideWith((ref) => FeedbackContentNotifier(_validFeedback())),
        contentStateProvider.overrideWith(
            (ref) => ContentNotifier(_state(const [hadith]))),
      ],
      child: Consumer(builder: (context, ref, _) {
        container = ProviderScope.containerOf(context);
        return MaterialApp.router(routerConfig: ref.watch(routerProvider));
      }),
    ));
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  testWidgets('A5: Ctrl+E exports even though feedback.json was never loaded',
      (tester) async {
    await pumpApp(tester, putStatus: 200, validSidecars: false);

    await ctrl(tester, LogicalKeyboardKey.keyE);

    expect(find.text('Export Blocked'), findsNothing,
        reason: 'an unloaded sidecar must not block the export');
    expect(find.textContaining('Export successful'), findsOneWidget);

    await teardown(tester);
  });

  testWidgets('A9: Ctrl+E while connected leaves the saved baseline alone',
      (tester) async {
    final container = await pumpApp(tester, putStatus: 200);
    final baseline = _state(const []);
    container.read(savedBaselineProvider.notifier).state = baseline;
    expect(container.read(isDirtyProvider), isTrue);

    await ctrl(tester, LogicalKeyboardKey.keyE);

    expect(find.textContaining('Export successful'), findsOneWidget,
        reason: 'precondition: the export itself ran');
    expect(container.read(savedBaselineProvider), baseline,
        reason: 'a ZIP download does not write to the server');
    expect(container.read(isDirtyProvider), isTrue);

    await teardown(tester);
  });

  testWidgets('A18: Ctrl+S with a failing server does not mark the session '
      'as synced', (tester) async {
    final container = await pumpApp(tester, putStatus: 500);
    container.read(savedBaselineProvider.notifier).state = _state(const []);
    expect(container.read(autoLoadProvider.notifier).loadedFromServer, isFalse);

    await ctrl(tester, LogicalKeyboardKey.keyS);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(container.read(autoLoadProvider.notifier).loadedFromServer, isFalse,
        reason: 'the writes were rejected, the server does not have this tree');

    await teardown(tester);
  });

  testWidgets('A18: Ctrl+S marks the session synced once the writes succeed',
      (tester) async {
    final container = await pumpApp(tester, putStatus: 200);
    container.read(savedBaselineProvider.notifier).state = _state(const []);

    await ctrl(tester, LogicalKeyboardKey.keyS);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(container.read(autoLoadProvider.notifier).loadedFromServer, isTrue);

    await teardown(tester);
  });

  testWidgets('A15: a rejected save tells the user the status and the reason',
      (tester) async {
    final container = await pumpApp(tester, putStatus: 403);
    container.read(savedBaselineProvider.notifier).state = _state(const []);

    await ctrl(tester, LogicalKeyboardKey.keyS);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final messages = <String>[
      for (final e in find.byType(Tooltip).evaluate())
        if ((e.widget as Tooltip).message != null)
          (e.widget as Tooltip).message!,
      for (final e in find.byType(Text).evaluate())
        if ((e.widget as Text).data != null) (e.widget as Text).data!,
    ];
    expect(messages.any((m) => m.contains('403')), isTrue,
        reason: 'the HTTP status of the failed save must be shown');
    expect(messages.any((m) => m.contains('Target is read-only')), isTrue,
        reason: 'the server message of the failed save must be shown');

    await teardown(tester);
  });
}
