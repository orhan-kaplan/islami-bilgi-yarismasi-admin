import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/id_counters.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/id_counters_sync_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/forms/series_form.dart';

// A2 follow-ups: the server counters are re-read (when the last merge is
// stale) as soon as a create form opens, so the id it assigns on save sits
// above what another tab recorded; and a fresh merge is shared, not repeated.

const _counters =
    '{"last_series_id":40,"last_book_id":1,"last_level_id":1,"last_question_id":1}';

void main() {
  late int countersGets;
  late MockClient mock;

  setUp(() {
    countersGets = 0;
    mock = MockClient((r) async {
      if (r.url.path == '/api/health') {
        return http.Response(
            '{"status":"ok","assetsRoot":"/x","readWrite":true}', 200);
      }
      if (r.method == 'GET' && r.url.path == '/api/files/data/id_counters.json') {
        countersGets++;
        return http.Response(_counters, 200, headers: {'etag': '"v1"'});
      }
      return http.Response('{"error":"nf"}', 404);
    });
  });

  testWidgets('opening a create form merges the server counters',
      (tester) async {
    late ProviderContainer container;
    final showForm = ValueNotifier(false);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        assetServerClientProvider
            .overrideWithValue(AssetServerClient(client: mock)),
        isServerConnectedProvider.overrideWithValue(true),
        serverConnectivityProvider.overrideWith(
            (ref) => _FixedConnectivity(ref, ServerConnectivity.connected)),
      ],
      child: Consumer(builder: (context, ref, _) {
        container = ProviderScope.containerOf(context);
        // The app keeps the sync alive (AutoSaveController reads it).
        ref.watch(serverIdCountersSyncProvider);
        return MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: showForm,
              builder: (_, show, _) =>
                  show ? const SeriesForm() : const SizedBox(),
            ),
          ),
        );
      }),
    ));
    await tester.pumpAndSettle();
    expect(countersGets, 0, reason: 'no content yet: nothing merged on connect');

    showForm.value = true;
    await tester.pumpAndSettle();

    expect(countersGets, 1);
    expect(container.read(contentStateProvider).idCounters.series, 40);
    expect(container.read(contentStateProvider.notifier).nextSeriesId, 41);

    await tester.pumpWidget(const SizedBox());
  });

  test('a fresh merge is reused; force re-reads', () async {
    final container = ProviderContainer(overrides: [
      assetServerClientProvider
          .overrideWithValue(AssetServerClient(client: mock)),
      serverConnectivityProvider.overrideWith(
          (ref) => _FixedConnectivity(ref, ServerConnectivity.connected)),
    ]);
    addTearDown(container.dispose);
    final sync = container.read(serverIdCountersSyncProvider);

    expect(await sync.ensureMerged(), isTrue);
    expect(await sync.ensureMerged(), isTrue);
    expect(countersGets, 1, reason: 'within the freshness window');

    expect(await sync.ensureMerged(force: true), isTrue);
    expect(countersGets, 2);
  });

  test('addBook with a stale id moves a default content file with the id', () {
    final n = ContentNotifier(const ContentState(
      series: [],
      books: [],
      contentFiles: {},
      rewards: [],
      hadiths: [],
    ));
    n.mergeIdCounters(const IdCounters(book: 7));
    final id = n.addBook(const BookModel(
      id: 3,
      title: 'New',
      description: 'd',
      assetImage: 'assets/images/book_3/c.webp',
      bookOrder: 1,
      seriesId: 1,
      contentFile: 'book_3.json',
    ));
    expect(id, 8);
    expect(n.state.books.single.contentFile, 'book_8.json');
    expect(n.state.contentFiles.keys, ['book_8.json'],
        reason: 'a deleted book_3.json must not be reused');
  });
}

class _FixedConnectivity extends ServerConnectivityNotifier {
  _FixedConnectivity(super.ref, ServerConnectivity status) {
    state = status;
  }
}
