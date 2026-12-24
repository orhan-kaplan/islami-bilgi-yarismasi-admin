import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/core/constants/asset_server_config.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/feedback_models.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/game_config_models.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/question_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/reward_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_reference_detector.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/game_config_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/search_engine.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/feedback_content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/validation_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/content_explorer_screen.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/question_form.dart';

import 'helpers/file_versions.dart';

FeedbackContentState _validFeedbackState({
  String profileImage = 'images/seed/profile_icon_seed.webp',
}) {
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
    titles: [
      PlayerTitleModel(
        title: 'İlim Yolcusu',
        icon: '🌱',
        requiredBooks: 0,
        profileImage: profileImage,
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

class _LoadedFeedbackNotifier extends StateNotifier<FeedbackLoadStatus>
    implements FeedbackLoadNotifier {
  _LoadedFeedbackNotifier() : super(FeedbackLoadStatus.loaded);
  @override
  bool get hasLoadedOnce => true;
  @override
  Future<void> performLoad({bool force = false}) async {}
  @override
  void markLoaded() => state = FeedbackLoadStatus.loaded;
}

class _LoadedGameConfigNotifier extends StateNotifier<GameConfigLoadStatus>
    implements GameConfigLoadNotifier {
  _LoadedGameConfigNotifier() : super(GameConfigLoadStatus.loaded);
  @override
  Future<void> performLoad({bool force = false}) async {}
  @override
  void markLoaded() => state = GameConfigLoadStatus.loaded;
}

class _LoadedAutoLoadNotifier extends StateNotifier<AutoLoadStatus>
    implements AutoLoadNotifier {
  _LoadedAutoLoadNotifier() : super(AutoLoadStatus.loaded);
  @override
  bool get hasLoadedOnce => true;
  @override
  bool get loadedFromServer => true;
  @override
  Future<void> performAutoLoad({bool force = false}) async {}
  @override
  void markSessionLoaded() {}
  @override
  void markSyncedToServer() {}
}

void main() {
  group('B-A1 & P-5: Missing asset validation & selective re-evaluation', () {
    test(
        'AssetReferenceDetector detects feedback title profile images and game_config audio references',
        () {
      final feedback =
          _validFeedbackState(profileImage: 'images/seed/profile_icon_seed.webp');
      final refs = AssetReferenceDetector.findReferences(
        ContentState.empty(),
        'assets/images/seed/profile_icon_seed.webp',
        feedback: feedback,
      );
      expect(refs, hasLength(1));
      expect(refs.single.type, AssetReferenceType.feedback);
      expect(
        AssetReferenceDetector.isReferenced(
          ContentState.empty(),
          'images/seed/profile_icon_seed.webp',
          feedback: feedback,
        ),
        isTrue,
      );

      final customAudio = GameConfigState.defaults.copyWith(
        audio: const AudioGameConfig(
          correct: 'custom_ok.mp3',
          wrong: 'wrong.mp3',
          win: 'win.mp3',
        ),
      );
      final audioRefs = AssetReferenceDetector.findAudioReferences(
        customAudio,
        'audio/custom_ok.mp3',
      );
      expect(audioRefs, hasLength(1));
      expect(audioRefs.single.type, AssetReferenceType.gameConfig);
    });

    test(
        'reports every source file referencing a missing asset (including feedback.json) and ignores unrelated text edits',
        () async {
      var listCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path.startsWith('/api/list/')) {
          listCalls++;
          return http.Response('[]', 200);
        }
        return http.Response('', 200);
      });

      final container = ProviderContainer(
        overrides: [
          replaceableFiles,
          assetServerClientProvider.overrideWithValue(
            AssetServerClient(
              baseUrl: 'http://localhost:8080',
              client: mockClient,
            ),
          ),
          isServerConnectedProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);

      const sharedMissing = 'assets/images/shared/missing.png';
      container.read(contentStateProvider.notifier).importContent(
            const ContentState(
              series: [
                SeriesModel(
                  id: 1,
                  name: 'S1',
                  sortOrder: 1,
                  isLocked: false,
                  iconEmoji: '📚',
                ),
              ],
              books: [
                BookModel(
                  id: 1,
                  title: 'B1',
                  description: 'Desc',
                  assetImage: sharedMissing,
                  bookOrder: 1,
                  seriesId: 1,
                  contentFile: 'book_1.json',
                ),
              ],
              contentFiles: {
                'book_1.json': [
                  LevelModel(
                    id: 1,
                    bookId: 1,
                    categoryName: 'Cat',
                    levelOrder: 1,
                    title: 'L1',
                    unlockScore: 0,
                    assetImage: sharedMissing,
                    questions: [
                      QuestionModel(
                        id: 1,
                        questionText: 'Initial question?',
                        optionA: 'A',
                        optionB: 'B',
                        optionC: 'C',
                        optionD: 'D',
                        correctOption: 'A',
                        type: 'multiple_choice',
                      ),
                    ],
                  ),
                ],
              },
              rewards: [
                RewardModel(
                  title: 'R1',
                  description: 'Reward',
                  assetImage: sharedMissing,
                  unlockBookId: 1,
                ),
              ],
              hadiths: [],
            ),
          );
      container.read(feedbackContentProvider.notifier).importContent(
            _validFeedbackState(profileImage: 'images/shared/missing.png'),
          );

      final sub = container.listen(
        missingAssetValidationProvider,
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(sub.close);

      final issues = await container.read(missingAssetValidationProvider.future);
      final sources = issues.map((i) => i.sourceFile).toSet();
      expect(
        sources,
        containsAll(<String>[
          'books.json',
          'content/book_1.json',
          'rewards.json',
          'feedback.json',
        ]),
        reason:
            'Every source file referencing a missing asset must receive a warning',
      );

      final callsAfterInitial = listCalls;
      // Mutate only question text (no asset_image change).
      container.read(contentStateProvider.notifier).updateQuestion(
            'book_1.json',
            1,
            0,
            const QuestionModel(
              id: 1,
              questionText: 'Updated question text only?',
              optionA: 'A',
              optionB: 'B',
              optionC: 'C',
              optionD: 'D',
              correctOption: 'A',
              type: 'multiple_choice',
            ),
          );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        listCalls,
        equals(callsAfterInitial),
        reason:
            'Editing question text without changing asset paths must not re-list asset directories',
      );
    });
  });

  group('B-A2: In-flight save race in Feedback & GameConfig auto-save', () {
    test(
        'FeedbackAutoSaveController does not drop an edit made while async validation is awaiting',
        () async {
      final putBodies = <String>[];

      final mockClient = MockClient((request) async {
        if (request.method == 'PUT' &&
            request.url.path == '/api/files/data/feedback.json') {
          putBodies.add(request.body);
          return http.Response('', 200);
        }
        return http.Response('', 200);
      });

      final container = ProviderContainer(
        overrides: [
          replaceableFiles,
          assetServerClientProvider.overrideWithValue(
            AssetServerClient(
              baseUrl: 'http://localhost:8080',
              client: mockClient,
            ),
          ),
          isServerConnectedProvider.overrideWithValue(true),
          feedbackLoadProvider.overrideWith((_) => _LoadedFeedbackNotifier()),
        ],
      );
      addTearDown(container.dispose);

      container
          .read(feedbackContentProvider.notifier)
          .importContent(_validFeedbackState());
      final controller = container.read(feedbackAutoSaveProvider.notifier);

      // Edit 1
      container.read(feedbackContentProvider.notifier).addMessage(
            'comeback',
            null,
            const FeedbackMessageModel(
              title: 'Edit 1',
              message: 'First',
              emoji: '1️⃣',
              shouldRepeat: true,
            ),
          );

      // Start flushing Edit 1. While _saveFile awaits validateFeedbackData(...)
      // (after snapshotting Edit 1, before setting _hasPendingChange = false),
      // schedule Edit 2 in the microtask queue!
      final flushFuture = controller.flushPendingSave();
      scheduleMicrotask(() {
        container.read(feedbackContentProvider.notifier).addMessage(
              'comeback',
              null,
              const FeedbackMessageModel(
                title: 'Edit 2',
                message: 'Second',
                emoji: '2️⃣',
                shouldRepeat: true,
              ),
            );
      });
      await flushFuture;

      if (!putBodies.last.contains('Edit 2')) {
        expect(
          controller.hasPendingChange,
          isTrue,
          reason:
              'Edit 2 arrived after Edit 1 was snapshotted and must not be marked clean',
        );
        await controller.flushPendingSave();
      }
      expect(putBodies.last, contains('Edit 2'));
    });

    test(
        'GameConfigAutoSaveController serializes overlapping flushPendingSave calls so an older PUT cannot race a newer PUT',
        () async {
      final firstPutGate = Completer<void>();
      final putBodies = <String>[];
      var inFlightPuts = 0;
      var maxConcurrentPuts = 0;

      final mockClient = MockClient((request) async {
        if (request.method == 'PUT' &&
            request.url.path == '/api/files/data/game_config.json') {
          inFlightPuts++;
          if (inFlightPuts > maxConcurrentPuts) {
            maxConcurrentPuts = inFlightPuts;
          }
          putBodies.add(request.body);
          if (putBodies.length == 1) {
            await firstPutGate.future;
          }
          inFlightPuts--;
          return http.Response('', 200);
        }
        return http.Response('', 200);
      });

      final container = ProviderContainer(
        overrides: [
          replaceableFiles,
          assetServerClientProvider.overrideWithValue(
            AssetServerClient(
              baseUrl: 'http://localhost:8080',
              client: mockClient,
            ),
          ),
          isServerConnectedProvider.overrideWithValue(true),
          gameConfigLoadProvider
              .overrideWith((_) => _LoadedGameConfigNotifier()),
        ],
      );
      addTearDown(container.dispose);

      container
          .read(gameConfigProvider.notifier)
          .importContent(GameConfigState.defaults);
      final controller = container.read(gameConfigAutoSaveProvider.notifier);

      // Edit 1: lives = 4
      container.read(gameConfigProvider.notifier).importContent(
            GameConfigState.defaults.copyWith(
              quiz: GameConfigState.defaults.quiz.copyWith(lives: 4),
            ),
          );

      final firstFlush = controller.flushPendingSave();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(putBodies.length, 1);

      // Edit 2 + second Cmd+S flush while first PUT is still in flight:
      container.read(gameConfigProvider.notifier).importContent(
            GameConfigState.defaults.copyWith(
              quiz: GameConfigState.defaults.quiz.copyWith(lives: 7),
            ),
          );
      final secondFlush = controller.flushPendingSave();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        maxConcurrentPuts,
        1,
        reason:
            'Overlapping saves must serialize so an older slow PUT cannot race a newer PUT',
      );

      firstPutGate.complete();
      await Future.wait([firstFlush, secondFlush]);

      expect(putBodies.length, 2);
      final lastJson = jsonDecode(putBodies.last) as Map<String, dynamic>;
      expect((lastJson['quiz'] as Map<String, dynamic>)['lives'], 7);
      expect(controller.hasPendingChange, isFalse);
    });
  });

  group('B-A3: Cross-file validation recovery in AutoSaveController', () {
    test(
        'debounced auto-save automatically unblocks and saves a blocked file when another file resolves its error',
        () async {
      final capturedPuts = <String>[];
      final mockClient = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('data/id_counters.json')) {
          return http.Response('{"error":"not found"}', 404);
        }
        if (request.method == 'PUT') {
          capturedPuts.add(request.url.path);
        }
        return http.Response('', 200);
      });

      const initial = ContentState(
        series: [
          SeriesModel(
            id: 1,
            name: 'Series 1',
            sortOrder: 1,
            isLocked: false,
            iconEmoji: '📚',
          ),
        ],
        books: [
          BookModel(
            id: 1,
            title: 'Book 1',
            description: 'Desc',
            assetImage: 'assets/images/b1.png',
            bookOrder: 1,
            seriesId: 1,
            contentFile: 'book_1.json',
          ),
        ],
        contentFiles: {
          'book_1.json': [
            LevelModel(
              id: 1,
              bookId: 1,
              categoryName: 'Cat',
              levelOrder: 1,
              title: 'L1',
              unlockScore: 0,
              questions: [],
            ),
          ],
        },
        rewards: [],
        hadiths: [],
      );

      final container = ProviderContainer(
        overrides: [
          replaceableFiles,
          assetServerClientProvider.overrideWithValue(
            AssetServerClient(
              baseUrl: 'http://localhost:8080',
              client: mockClient,
            ),
          ),
          isServerConnectedProvider.overrideWithValue(true),
          autoLoadProvider.overrideWith((_) => _LoadedAutoLoadNotifier()),
        ],
      );
      addTearDown(container.dispose);

      container.read(contentStateProvider.notifier).importContent(initial);
      container.read(savedBaselineProvider.notifier).state =
          container.read(contentStateProvider);
      container.read(autoSaveControllerProvider);

      // Step 1: Point Book 1 to non-existent seriesId: 2 -> books.json is blocked!
      container.read(contentStateProvider.notifier).updateBook(
            const BookModel(
              id: 1,
              title: 'Book 1',
              description: 'Desc',
              assetImage: 'assets/images/b1.png',
              bookOrder: 1,
              seriesId: 2,
              contentFile: 'book_1.json',
            ),
          );

      // Wait for debounce timer to fire and block books.json.
      await Future<void>.delayed(const Duration(milliseconds: 2300));
      expect(container.read(autoSaveControllerProvider), SaveStatus.error);
      expect(
        capturedPuts.where((p) => p.endsWith('data/books.json')),
        isEmpty,
      );

      // Step 2: Add Series 2 (mutates series.json, fixing books.json's cross-reference!)
      // Wait for debounced auto-save WITHOUT manual flushPendingSaves().
      container.read(contentStateProvider.notifier).addSeries(
            const SeriesModel(
              id: 2,
              name: 'Series 2',
              sortOrder: 2,
              isLocked: false,
              iconEmoji: '🌙',
            ),
          );

      await Future<void>.delayed(const Duration(milliseconds: 2400));

      expect(
        capturedPuts.where((p) => p.endsWith('data/series.json')),
        isNotEmpty,
      );
      expect(
        capturedPuts.where((p) => p.endsWith('data/books.json')),
        isNotEmpty,
        reason:
            'books.json was blocked by missing seriesId=2 and must automatically re-schedule on debounce once Series 2 is added',
      );
      expect(container.read(autoSaveControllerProvider), SaveStatus.saved);
      expect(container.read(isDirtyProvider), isFalse);
    });
  });

  group('B-A4: Form Undo sync, live question preview, and unsaved draft guard',
      () {
    testWidgets(
        'Undo updates open SeriesForm TextEditingController instead of keeping stale text',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final container = ProviderContainer(
        overrides: [
          replaceableFiles,
          isServerConnectedProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      container.read(contentStateProvider.notifier).importContent(
            const ContentState(
              series: [
                SeriesModel(
                  id: 1,
                  name: 'Original Series',
                  sortOrder: 1,
                  isLocked: false,
                  iconEmoji: '📚',
                ),
              ],
              books: [],
              contentFiles: {},
              rewards: [],
              hadiths: [],
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: ContentExplorerScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Series 1 in EditPanel
      await tester.tap(find.text('Original Series'));
      await tester.pumpAndSettle();

      final nameField = find.widgetWithText(TextFormField, 'Name *');
      expect(nameField, findsOneWidget);

      await tester.enterText(nameField, 'Renamed Series');
      await tester.tap(find.text('Update Series'));
      await tester.pumpAndSettle();
      expect(
        container.read(contentStateProvider).series.first.name,
        'Renamed Series',
      );

      // Click Undo in the toolbar
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();

      expect(
        container.read(contentStateProvider).series.first.name,
        'Original Series',
      );
      final textField = tester.widget<TextField>(
        find.descendant(of: nameField, matching: find.byType(TextField)),
      );
      expect(
        textField.controller!.text,
        'Original Series',
        reason: 'Open SeriesForm controller must refresh when Undo restores state',
      );
    });

    testWidgets(
        'QuestionForm Preview button previews live unsaved draft edits',
        (tester) async {
      const savedQuestion = QuestionModel(
        id: 10,
        questionText: 'Saved Question Text',
        optionA: 'Opt A',
        optionB: 'Opt B',
        optionC: 'Opt C',
        optionD: 'Opt D',
        correctOption: 'A',
        type: 'multiple_choice',
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: QuestionForm(
                question: savedQuestion,
                onSave: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final qField = find.widgetWithText(TextFormField, 'Question Text *');
      await tester.enterText(qField, 'Live Unsaved Draft Question');
      await tester.pump();

      await tester.tap(find.byTooltip('Preview'));
      await tester.pumpAndSettle();

      // Verify inside the opened Dialog that the draft text is shown.
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Live Unsaved Draft Question'),
        ),
        findsOneWidget,
        reason: 'Preview dialog must render current unsaved form inputs',
      );
    });

    testWidgets(
        'Unsaved form draft marks hasUnsavedWorkProvider and asks confirmation before switching selection',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final container = ProviderContainer(
        overrides: [
          replaceableFiles,
          isServerConnectedProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      const initial = ContentState(
        series: [
          SeriesModel(
            id: 1,
            name: 'Series Alpha',
            sortOrder: 1,
            isLocked: false,
            iconEmoji: '📚',
          ),
          SeriesModel(
            id: 2,
            name: 'Series Beta',
            sortOrder: 2,
            isLocked: false,
            iconEmoji: '🌙',
          ),
        ],
        books: [],
        contentFiles: {},
        rewards: [],
        hadiths: [],
      );
      container.read(contentStateProvider.notifier).importContent(initial);
      container.read(savedBaselineProvider.notifier).state =
          container.read(contentStateProvider);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: ContentExplorerScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(container.read(hasUnsavedWorkProvider), isFalse);

      await tester.tap(find.text('Series Alpha'));
      await tester.pumpAndSettle();

      final nameField = find.widgetWithText(TextFormField, 'Name *');
      await tester.enterText(nameField, 'Series Alpha Unsaved Draft');
      await tester.pump();

      expect(
        container.read(hasUnsavedWorkProvider),
        isTrue,
        reason: 'Unsaved form edits must flag hasUnsavedWorkProvider',
      );

      // Attempt to switch selection to Series Beta without saving.
      await tester.tap(find.text('Series Beta'));
      await tester.pumpAndSettle();

      expect(
        find.byType(AlertDialog),
        findsOneWidget,
        reason:
            'Switching tree selection while form has unsaved draft edits must ask confirmation',
      );

      // Unmount widget tree and dispose container before FakeAsync checks pending timers
      // (hasUnsavedWorkProvider initializes ConnectivityNotifier's 30s health poll timer).
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    });
  });

  group('B-A5, P-5 & B-S1: URL encoding, SearchEngine >=1000 questions, and GameConfig parity',
      () {
    test('percent-encodes # and ? inside file and directory segments', () {
      expect(
        AssetServerConfig.fileUrl('images/book_1/a#1?2.png', cacheBuster: 99),
        '${AssetServerConfig.baseUrl}/api/files/images/book_1/a%231%3F2.png?t=99',
      );
      expect(
        AssetServerConfig.listUrl('images/folder#1'),
        '${AssetServerConfig.baseUrl}/api/list/images/folder%231',
      );
    });

    test(
        'SearchResult.isQuestionMatch does not collide when a level has >= 1000 questions',
        () {
      final level1Questions = List<QuestionModel>.generate(
        1001,
        (i) => QuestionModel(
          id: i + 1,
          questionText: i == 1000 ? 'ÖzelArananTerim' : 'Sıradan soru $i',
          optionA: 'A',
          optionB: 'B',
          optionC: 'C',
          optionD: 'D',
          correctOption: 'A',
          type: 'multiple_choice',
        ),
      );
      const level2Questions = [
        QuestionModel(
          id: 2001,
          questionText: 'Tamamen farklı soru',
          optionA: 'A',
          optionB: 'B',
          optionC: 'C',
          optionD: 'D',
          correctOption: 'A',
          type: 'multiple_choice',
        ),
      ];

      final state = ContentState(
        series: const [
          SeriesModel(
            id: 1,
            name: 'S1',
            sortOrder: 1,
            isLocked: false,
            iconEmoji: '📚',
          ),
        ],
        books: const [
          BookModel(
            id: 1,
            title: 'B1',
            description: 'D',
            assetImage: 'assets/images/b1.png',
            bookOrder: 1,
            seriesId: 1,
            contentFile: 'book_1.json',
          ),
        ],
        contentFiles: {
          'book_1.json': [
            LevelModel(
              id: 1,
              bookId: 1,
              categoryName: 'Cat',
              levelOrder: 1,
              title: 'L1',
              unlockScore: 0,
              questions: level1Questions,
            ),
            const LevelModel(
              id: 2,
              bookId: 1,
              categoryName: 'Cat',
              levelOrder: 2,
              title: 'L2',
              unlockScore: 0,
              questions: level2Questions,
            ),
          ],
        },
        rewards: const [],
        hadiths: const [],
      );

      final result = SearchEngine.filter(state, 'ÖzelArananTerim');
      expect(result.isQuestionMatch(1, 1000), isTrue);
      expect(
        result.isQuestionMatch(2, 0),
        isFalse,
        reason: 'Level 1 index 1000 must not collide with Level 2 index 0',
      );
    });

    test(
        'GameConfigState round-trips optional quiz timer, speed quiz scoring, and audio fields while keeping default output clean',
        () {
      expect(
        GameConfigState.defaults.toJson().containsKey('audio'),
        isFalse,
      );
      expect(
        (GameConfigState.defaults.toJson()['quiz'] as Map<String, dynamic>)
            .containsKey('question_time_limit_seconds'),
        isFalse,
      );

      final customized = GameConfigState.defaults.copyWith(
        quiz: GameConfigState.defaults.quiz
            .copyWith(questionTimeLimitSeconds: 45),
        speedQuiz: GameConfigState.defaults.speedQuiz.copyWith(
          warningSeconds: 5,
          wrongStreakLimit: 4,
          baseScore: 20,
          comboMultiplier: 3,
          basePenalty: 4,
          penaltyMultiplier: 1,
        ),
        audio: const AudioGameConfig(
          correct: 'ding.mp3',
          wrong: 'buzz.ogg',
          win: 'fanfare.wav',
        ),
      );
      expect(validateGameConfigData(customized), isEmpty);

      final roundTripped = GameConfigState.fromJson(customized.toJson());
      expect(roundTripped.quiz.questionTimeLimitSeconds, 45);
      expect(roundTripped.speedQuiz.warningSeconds, 5);
      expect(roundTripped.speedQuiz.wrongStreakLimit, 4);
      expect(roundTripped.speedQuiz.baseScore, 20);
      expect(roundTripped.speedQuiz.comboMultiplier, 3);
      expect(roundTripped.speedQuiz.basePenalty, 4);
      expect(roundTripped.speedQuiz.penaltyMultiplier, 1);
      expect(roundTripped.audio.correct, 'ding.mp3');
      expect(roundTripped.audio.wrong, 'buzz.ogg');
      expect(roundTripped.audio.win, 'fanfare.wav');

      final invalid = customized.copyWith(
        quiz: customized.quiz.copyWith(questionTimeLimitSeconds: 0),
        audio: customized.audio.copyWith(correct: '../escape.mp3'),
      );
      final errors = validateGameConfigData(invalid);
      expect(
        errors,
        contains('quiz.question_time_limit_seconds must be a positive integer'),
      );
      expect(
        errors.any((e) => e.startsWith('audio.correct')),
        isTrue,
      );
    });
  });
}
