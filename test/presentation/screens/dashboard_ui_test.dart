// DashboardScreen, ZIP indirmesi için `file_download_web.dart` üzerinden
// `dart:js_interop`'a bağlı — VM'de pump edilemez.
@TestOn('chrome')
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web/web.dart' as web;
import 'package:islami_bilgi_yarismasi_admin/data/models/level_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/series_model.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/explorer/content_explorer_screen.dart';

import 'package:islami_bilgi_yarismasi_admin/core/theme/admin_theme.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/hadith_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_load_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/validation_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/dashboard/dashboard_screen.dart';

/// Auto-load durumunu sabitleyen stub — gerçek notifier bağlantı bekliyor.
class _StubAutoLoad extends AutoLoadNotifier {
  _StubAutoLoad(super._ref, AutoLoadStatus initial) {
    state = initial;
  }
}

void main() {
  const hadith = HadithModel(text: 'Mevcut hadis', source: 'Buhârî');

  const book = BookModel(
    id: 1,
    title: 'Book 1',
    description: 'Desc',
    assetImage: 'assets/images/book_1/cover.webp',
    bookOrder: 1,
    seriesId: 1,
    contentFile: 'book_1.json',
  );

  ContentState quizState() => const ContentState(
        series: [],
        books: [book],
        contentFiles: {},
        rewards: [],
        hadiths: [],
      );

  ContentState hadithsOnlyState() => const ContentState(
        series: [],
        books: [],
        contentFiles: {},
        rewards: [],
        hadiths: [hadith],
      );

  ValidationIssue issue(
    ValidationSeverity severity, {
    String sourceFile = 'books.json',
    String message = 'test issue',
  }) =>
      ValidationIssue(
        severity: severity,
        sourceFile: sourceFile,
        jsonPath: r'$',
        message: message,
      );

  Future<void> pumpDashboard(
    WidgetTester tester, {
    ContentState? state,
    List<ValidationIssue> issues = const [],
    AutoLoadStatus status = AutoLoadStatus.loaded,
    AutoLoadFailure? failure,
    ThemeData? theme,
    GoRouter? router,
    // Loading banner'daki sonsuz spinner pumpAndSettle'ı bitirmiyor.
    bool settle = true,
    bool connected = false,
  }) async {
    final overrides = <Override>[
      isServerConnectedProvider.overrideWithValue(connected),
      // Connectivity notifier gerçek health polling'i başlatıyor; mock
      // client anında dönünce timeout timer'ı da kurulmuyor.
      assetServerClientProvider.overrideWithValue(
        AssetServerClient(
          baseUrl: 'http://localhost:8080',
          client: MockClient((_) async => http.Response('down', 500)),
        ),
      ),
      contentStateProvider
          .overrideWith((ref) => ContentNotifier(state ?? ContentState.empty())),
      allValidationResultsProvider.overrideWithValue(issues),
      autoLoadProvider.overrideWith((ref) => _StubAutoLoad(ref, status)),
      autoLoadErrorProvider.overrideWith((ref) => failure),
    ];

    await tester.pumpWidget(ProviderScope(
      overrides: overrides,
      child: router == null
          ? MaterialApp(theme: theme, home: const DashboardScreen())
          : MaterialApp.router(theme: theme, routerConfig: router),
    ));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  /// ProviderScope'u söküp connectivity'nin periodic timer'ını iptal eder.
  Future<void> teardownScope(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  GoRouter routerWithValidationStub() => GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const DashboardScreen()),
          GoRoute(
            path: '/validation',
            builder: (_, _) =>
                const Scaffold(body: Center(child: Text('VALIDATION STUB'))),
          ),
        ],
      );

  for (final connected in [true, false]) {
    testWidgets(
      'dashboard cannot claim 100% with ${connected ? "failed" : "offline"} asset checks',
      (tester) async {
        await pumpDashboard(tester, state: quizState(), connected: connected);
        expect(find.text('All validation checks passing'), findsNothing);
        expect(find.text('100%'), findsNothing);
        expect(
          find.textContaining(RegExp('Asset checks (incomplete|skipped)')),
          findsWidgets,
        );
        if (connected) {
          expect(find.textContaining('images/book_1'), findsOneWidget);
        }
        await teardownScope(tester);
      },
    );
  }

  testWidgets(
    'wide dashboard distributes counts across the summary and opens Explorer',
    (tester) async {
      tester.view.physicalSize = const Size(1366, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const DashboardScreen()),
          GoRoute(
            path: '/explorer',
            builder: (_, _) => const Scaffold(body: Text('Explorer route')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await pumpDashboard(tester, state: quizState(), router: router);
      final first = tester.getCenter(find.text('Series'));
      final last = tester.getCenter(find.text('Questions'));
      expect(last.dx - first.dx, greaterThan(1366 * .55));
      expect((last.dy - first.dy).abs(), lessThan(1));
      await tester.tap(find.text('Open Explorer'));
      await tester.pumpAndSettle();
      expect(find.text('Explorer route'), findsOneWidget);
      await teardownScope(tester);
    },
  );

  testWidgets('dashboard counters open a searchable record list', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const DashboardScreen()),
        GoRoute(path: '/explorer', builder: (_, _) => const Text('Editor')),
      ],
    );
    addTearDown(router.dispose);
    await pumpDashboard(tester, state: quizState(), router: router);
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(DashboardScreen)),
      listen: false,
    );
    await tester.tap(find.text('Books'));
    await tester.pumpAndSettle();
    expect(find.text('Book 1'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'unknown');
    await tester.pump();
    expect(find.text('Book 1'), findsNothing);
    await tester.enterText(find.byType(TextField), 'BOOK');
    await tester.pump();
    await tester.tap(find.text('Book 1'));
    await tester.pumpAndSettle();
    expect(find.text('Editor'), findsOneWidget);
    expect((scope.read(explorerSelectionProvider) as SelectedBook).bookId, 1);
    await teardownScope(tester);
  });

  testWidgets('quick creation targets the chosen level', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const DashboardScreen()),
        GoRoute(path: '/explorer', builder: (_, _) => const Text('Editor')),
      ],
    );
    addTearDown(router.dispose);
    await pumpDashboard(
      tester,
      state: quizState().copyWith(
        contentFiles: const {
          'book_1.json': [
            LevelModel(
              id: 42,
              bookId: 1,
              categoryName: 'Topic',
              levelOrder: 1,
              title: 'Choose this level',
              unlockScore: 0,
              questions: [],
            ),
          ],
        },
      ),
      router: router,
    );
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(DashboardScreen)),
      listen: false,
    );
    await tester.tap(find.text('New question'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose this level'));
    await tester.pumpAndSettle();
    final selected = scope.read(explorerSelectionProvider) as CreateQuestion;
    expect(selected.levelId, 42);
    expect(selected.contentFile, 'book_1.json');
    await teardownScope(tester);
  });

  testWidgets(
    'work status distinguishes pending files and incomplete coverage',
    (tester) async {
      final current = quizState().copyWith(idCounters: quizState().usedIds);
      await pumpDashboard(tester, state: current, connected: true);
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(DashboardScreen)),
        listen: false,
      );
      scope.read(savedBaselineProvider.notifier).state = current;
      scope
          .read(contentStateProvider.notifier)
          .updateBook(book.copyWith(title: 'Changed book'));
      await tester.pumpAndSettle();
      expect(find.text('1 pending file'), findsOneWidget);
      expect(find.text('Last server save'), findsOneWidget);
      expect(find.text('Last full validation'), findsOneWidget);
      expect(find.text('Incomplete'), findsOneWidget);
      expect(find.text('images/book_1'), findsOneWidget);
      await teardownScope(tester);
    },
  );

  testWidgets(
    'recent edits persist only IDs and resolve live titles across scopes',
    (tester) async {
      const key = 'iby.admin.recent.v1';
      final storage = web.window.localStorage;
      storage.removeItem(key);
      addTearDown(() => storage.removeItem(key));
      await pumpDashboard(
        tester,
        state: quizState().copyWith(books: [
          book,
          book.copyWith(id: 2, title: 'Untouched book', contentFile: 'book_2.json'),
        ]),
      );
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(DashboardScreen)),
        listen: false,
      );
      scope
          .read(historyProvider.notifier)
          .pushState(scope.read(contentStateProvider));
      scope
          .read(contentStateProvider.notifier)
          .updateBook(book.copyWith(title: 'Private title'));
      await tester.pumpAndSettle();
      expect(find.text('Private title'), findsOneWidget);
      expect(find.text('Untouched book'), findsNothing);
      await teardownScope(tester);
      expect(storage.getItem(key), contains('Book'));
      expect(storage.getItem(key), isNot(contains('Private title')));
      await pumpDashboard(
        tester,
        state: quizState().copyWith(
          books: [book.copyWith(title: 'Current title')],
        ),
      );
      expect(find.text('Current title'), findsOneWidget);
      await teardownScope(tester);
      await pumpDashboard(
        tester,
        state: quizState().copyWith(books: [book.copyWith(id: 2)]),
      );
      expect(find.text('Book 1'), findsNothing);
      await teardownScope(tester);
    },
  );

  testWidgets('a 360px window leaves room for the entire incomplete chip', (
    tester,
  ) async {
    // The persistent navigation rail occupies another 81px.
    tester.view.physicalSize = const Size(279, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpDashboard(tester, state: quizState(), connected: true);
    final chip = find.widgetWithText(Chip, 'Incomplete');
    final label = tester.renderObject<RenderParagraph>(find.text('Incomplete'));
    expect(tester.getSize(chip).width,
        greaterThanOrEqualTo(label.getMaxIntrinsicWidth(double.infinity) + 32));
    await teardownScope(tester);
  });

  testWidgets('resuming a draft reveals the editor behind narrow JSON', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/explorer',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => Scaffold(body: shell),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(path: '/', builder: (_, _) => const DashboardScreen()),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: '/explorer', builder: (_, _) => const ContentExplorerScreen()),
            ]),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    final state = quizState().copyWith(series: const [
      SeriesModel(id: 1, name: 'Group', sortOrder: 1, isLocked: false, iconEmoji: 'G'),
    ]);
    await pumpDashboard(tester, state: state, router: router);
    await tester.tap(find.text('Group'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Group'), 'Draft title');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Toggle JSON Preview'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Draft title'), findsNothing);
    router.go('/');
    await tester.pumpAndSettle();
    final resume = find.text('Resume unsaved form');
    await tester.ensureVisible(resume);
    await tester.pumpAndSettle();
    await tester.tap(resume);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Draft title'), findsOneWidget);
    expect(find.text('Discard unsaved changes?'), findsNothing);
    await teardownScope(tester);
  });

  testWidgets('a stale draft flag offers no resume without a selection', (
    tester,
  ) async {
    await pumpDashboard(tester, state: quizState());
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(DashboardScreen)), listen: false,
    );
    scope.read(formDraftDirtyProvider.notifier).state = true;
    await tester.pumpAndSettle();
    expect(find.text('Resume unsaved form'), findsNothing);
    await teardownScope(tester);
  });

  group('health score summary', () {
    testWidgets('warning-only issues do not render an empty Critical Issues card',
        (tester) async {
      await pumpDashboard(
        tester,
        state: quizState(),
        issues: List.generate(3, (_) => issue(ValidationSeverity.warning)),
      );

      expect(find.textContaining('Critical Issues'), findsNothing,
          reason: 'error yokken kırmızı "(0 total)" kartı gösterilmemeli');
      expect(find.textContaining('3 warnings'), findsOneWidget,
          reason: 'skoru düşüren warning sayısı ekranda görünmeli');

      await teardownScope(tester);
    });

    testWidgets('errors and warnings are both counted in the summary line',
        (tester) async {
      await pumpDashboard(
        tester,
        state: quizState(),
        issues: [
          issue(ValidationSeverity.error),
          issue(ValidationSeverity.warning),
          issue(ValidationSeverity.warning),
        ],
      );

      expect(find.textContaining('1 error'), findsOneWidget);
      expect(find.textContaining('2 warnings'), findsOneWidget);
      expect(find.textContaining('Critical Issues (1 total)'), findsOneWidget);

      await teardownScope(tester);
    });
  });

  group('empty vs non-empty content', () {
    testWidgets('a hadiths-only session is not reported as empty',
        (tester) async {
      await pumpDashboard(tester, state: hadithsOnlyState());

      expect(find.text('No content loaded'), findsNothing,
          reason: 'hadis dolu oturum boş sayılmamalı');
      expect(find.text('Health Score'), findsOneWidget,
          reason: 'health score gizlenmemeli');

      final exportButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Export ZIP'),
      );
      expect(exportButton.onPressed, isNotNull,
          reason: 'hadis içeriği export edilebilmeli');

      await teardownScope(tester);
    });

    testWidgets('a truly empty session still shows the prompt', (tester) async {
      await pumpDashboard(tester);

      expect(find.text('No content loaded'), findsOneWidget);
      final exportButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Export ZIP'),
      );
      expect(exportButton.onPressed, isNull);

      await teardownScope(tester);
    });

    testWidgets('disabled Export ZIP explains why it is disabled',
        (tester) async {
      await pumpDashboard(tester);

      final tooltip = tester.widget<Tooltip>(
        find.ancestor(
          of: find.widgetWithText(FilledButton, 'Export ZIP'),
          matching: find.byType(Tooltip),
        ),
      );
      expect(tooltip.message, isNotNull);
      expect(tooltip.message!.toLowerCase(), contains('import'),
          reason: 'gri butonun sebebi ve çıkış yolu yazmalı');

      await teardownScope(tester);
    });
  });

  group('auto-load states', () {
    testWidgets('loading hides the empty prompt and disables import',
        (tester) async {
      await pumpDashboard(
        tester,
        status: AutoLoadStatus.loading,
        settle: false,
      );

      expect(find.text('Loading content from asset server...'), findsOneWidget);
      expect(find.text('No content loaded'), findsNothing,
          reason: 'yükleme sürerken "içerik yok" denmemeli');

      final importButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Import'),
      );
      expect(importButton.onPressed, isNull,
          reason: 'auto-load sürerken import yarışa girmemeli');

      await teardownScope(tester);
    });

    testWidgets('an unreachable server keeps the start-the-server hint',
        (tester) async {
      await pumpDashboard(
        tester,
        status: AutoLoadStatus.failed,
        failure: const AutoLoadFailure(
          serverReachable: false,
          message: 'ClientException: Connection refused',
        ),
      );

      expect(find.text('Asset server unavailable'), findsOneWidget);
      expect(find.textContaining('dart run bin/server.dart'), findsOneWidget);
      expect(find.textContaining('Connection refused'), findsOneWidget,
          reason: 'gerçek hata metni yutulmamalı');

      await teardownScope(tester);
    });

    testWidgets('a reachable server reports the real failure instead of "start the server"',
        (tester) async {
      await pumpDashboard(
        tester,
        status: AutoLoadStatus.failed,
        failure: const AutoLoadFailure(
          serverReachable: true,
          message: 'AssetServerException(404): data/series.json',
        ),
      );

      expect(find.text('Asset server unavailable'), findsNothing,
          reason: 'sunucu ayaktayken "sunucu yok" demek yanlış yönlendiriyor');
      expect(find.textContaining('data/series.json'), findsOneWidget);
      expect(find.textContaining('dart run bin/server.dart'), findsNothing,
          reason: 'çalışan sunucu için başlatma komutu gösterilmemeli');
      expect(find.widgetWithText(OutlinedButton, 'Retry'), findsOneWidget);

      await teardownScope(tester);
    });
  });

  group('narrow window layout', () {
    testWidgets('dashboard does not overflow at 360px width', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpDashboard(
        tester,
        state: quizState(),
        issues: [
          issue(ValidationSeverity.error, message: 'Book 1 has no levels'),
          issue(ValidationSeverity.warning),
        ],
      );

      expect(tester.takeException(), isNull,
          reason: 'dar pencerede RenderFlex overflow olmamalı');

      await teardownScope(tester);
    });

    testWidgets('the failed banner does not overflow at 360px width',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpDashboard(
        tester,
        state: quizState(),
        status: AutoLoadStatus.failed,
        failure: const AutoLoadFailure(
          serverReachable: false,
          message: 'ClientException: Connection refused',
        ),
      );

      expect(tester.takeException(), isNull);

      await teardownScope(tester);
    });
  });

  group('critical issues navigation', () {
    testWidgets('tapping an error opens the validation report', (tester) async {
      await pumpDashboard(
        tester,
        state: quizState(),
        issues: List.generate(
          7,
          (i) => issue(ValidationSeverity.error, message: 'Broken item $i'),
        ),
        router: routerWithValidationStub(),
      );

      expect(find.text('VALIDATION STUB'), findsNothing);

      final firstError = find.textContaining('Broken item 0');
      await tester.ensureVisible(firstError);
      await tester.pumpAndSettle();
      await tester.tap(firstError);
      await tester.pumpAndSettle();

      expect(find.text('VALIDATION STUB'), findsOneWidget,
          reason: 'hata satırı tıklanabilir olmalı');

      await teardownScope(tester);
    });

    testWidgets('tapping the overflow line opens the validation report',
        (tester) async {
      await pumpDashboard(
        tester,
        state: quizState(),
        issues: List.generate(
          7,
          (i) => issue(ValidationSeverity.error, message: 'Broken item $i'),
        ),
        router: routerWithValidationStub(),
      );

      final moreLine = find.textContaining('and 2 more');
      await tester.ensureVisible(moreLine);
      await tester.pumpAndSettle();
      await tester.tap(moreLine);
      await tester.pumpAndSettle();

      expect(find.text('VALIDATION STUB'), findsOneWidget);

      await teardownScope(tester);
    });
  });

  group('theme colors', () {
    testWidgets('count card labels follow the theme, not a fixed grey',
        (tester) async {
      await pumpDashboard(
        tester,
        state: quizState(),
        theme: adminDarkTheme,
      );

      final label = tester.widget<Text>(find.text('Series'));
      expect(label.style?.color, adminDarkTheme.colorScheme.onSurfaceVariant,
          reason: 'koyu temada sabit grey.shade600 okunmuyor');

      await teardownScope(tester);
    });

    testWidgets('the critical issues card uses the theme error container',
        (tester) async {
      await pumpDashboard(
        tester,
        state: quizState(),
        issues: [issue(ValidationSeverity.error)],
        theme: adminDarkTheme,
      );

      final card = tester.widget<Card>(
        find.ancestor(
          of: find.textContaining('Critical Issues'),
          matching: find.byType(Card),
        ),
      );
      expect(card.color, adminDarkTheme.colorScheme.errorContainer,
          reason: 'koyu temada açık kırmızı zemin kullanılmamalı');

      await teardownScope(tester);
    });
  });
}
